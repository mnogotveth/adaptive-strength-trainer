#!/bin/bash
# Проверка ТИПОВ кода приложений без Xcode: iPhone (iOS/ + Shared/) и часы (Watch/ + Shared/).
#
# Как: swiftc из Command Line Tools с целью Mac Catalyst (arm64-apple-ios17.0-macabi)
# и SDK macOS 15.5. Catalyst это API iOS для Mac, его версии совпадают с версиями iOS
# (macOS 15.5 = Catalyst 18.5), поэтому для кода iPhone это почти проверка
# «iOS 17 с SDK 18.5». SDK watchOS нет, поэтому код часов проверяется так же,
# а API часов, которых нет в Catalyst, подставляются заменами из scripts/typecheck/
# (они сверяются с SDK, этап 3).
# Код приложений компилируется до SIL (промежуточный язык компилятора) и дальше
# не идёт: -typecheck одних типов не видит части ошибок, которые Xcode покажет при
# сборке (переменная до присваивания, нет return, два @main, нарушение исключительного
# доступа, предупреждения о передаче несендабельных значений), а -emit-sil их видит.
# Это не сборка: нет машинного кода, линковки, подписи, запуска. Обе цели
# собираются в Xcode 16.4, эта проверка быстрее и Xcode не требует. Чего она не видит:
# docs/research/typecheck-without-xcode.md и docs/defense/apps-setup.md (раздел 5).
#
# Этапы (выполняются все, даже если ранний упал, чтобы видеть все ошибки сразу):
#   0) правила кода П1-П7 (поиск текста): то, чего Catalyst не заметит;
#   1) типы и проверки SIL кода iPhone;
#   2) сборка замен: модуль-заменитель WatchKit и WatchShims.swift;
#   3) сверка замен: контракт против настоящего SDK (-verify) и против замен,
#      сторож полноты (каждое имя из замен есть в контракте);
#   4) типы и проверки SIL кода часов вместе с заменами.
#
# Запуск: scripts/typecheck-apps.sh [--warnings-as-errors] [-h|--help]
# Коды выхода: 0 ошибок нет; 1 есть ошибки (или предупреждения при --warnings-as-errors);
# 2 проверку нельзя выполнить (нет swiftc, нет SDK с Catalyst, неизвестный параметр).
# Скрипт ничего не пишет в репозиторий (свои файлы только во временной папке)
# и не использует git, поэтому его копия проверяет копию проекта.
# Кэш модулей компилятора лежит в системной временной папке (/var/folders/...):
# первый запуск около минуты на этап, дальше секунды.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

# ---------------------------------------------------------------------------
# Константы и откуда они взялись.
# ---------------------------------------------------------------------------

# Минимальная iOS проекта (project.yml, options.deploymentTarget; следит К2
# в check_apps_config.py). Для часов та же: watchOS 10 и iOS 17 вышли вместе.
IOS_DEPLOYMENT_TARGET=17.0
# Xcode 16.4 собирает приложения с SDK iOS 18.5 (Xcode 16.4 Release Notes).
EXPECTED_CATALYST=18.5
TARGET="arm64-apple-ios${IOS_DEPLOYMENT_TARGET}-macabi"

# Имена модулей как у целей в project.yml.
PHONE_MODULE=TrainerPhone
WATCH_MODULE=TrainerWatch
# Контракты компилируются отдельным модулем, чтобы не смешиваться с кодом часов.
CONTRACT_MODULE=ShimContract

SHIM_DIR=scripts/typecheck
WATCHKIT_SHIM="$SHIM_DIR/WatchKit.swift"
WATCH_SHIMS="$SHIM_DIR/WatchShims.swift"
WATCH_SHIMS_CONTRACT="$SHIM_DIR/WatchShimsContract.swift"
WATCHKIT_CONTRACT="$SHIM_DIR/WatchKitContract.swift"

# Разрешённые ожидания -verify. В контракте WatchShims только «недоступно»:
# любое другое ожидание (например, {{cannot convert}}) -verify тоже принял бы,
# и сверка с SDK потеряла бы смысл. Счёт «*» (ноль и больше) запрещён тем, что его
# нет в выражении: ожидание обязано совпасть с настоящей ошибкой.
SHIMS_EXPECT_RE='expected-error( [1-9][0-9]*)? \{\{is unavailable in (Mac Catalyst|iOS)\}\}'
# В контракте WatchKit только предупреждение о switch без @unknown default и его пояснение.
WATCHKIT_EXPECT_RE='expected-(warning \{\{may have additional unknown values\}\}|note \{\{handle unknown values using "@unknown default"\}\})'

usage() {
    echo "Запуск: scripts/typecheck-apps.sh [--warnings-as-errors] [-h|--help]"
    echo "  --warnings-as-errors  код выхода 1, если в коде приложений есть предупреждения"
    echo "Переменная TYPECHECK_SDK задаёт путь к SDK macOS (по умолчанию xcrun --sdk macosx)."
}

warnings_as_errors=0
for arg in "$@"; do
    case "$arg" in
        --warnings-as-errors) warnings_as_errors=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "ОШИБКА: неизвестный параметр $arg"; usage; exit 2 ;;
    esac
done

# Русское окончание для «N файлов» (копия из check-apps.sh).
files_word() {
    local n=$1
    local mod100=$((n % 100))
    local mod10=$((n % 10))
    if [ "$mod100" -ge 11 ] && [ "$mod100" -le 14 ]; then
        echo "файлов"
    elif [ "$mod10" -eq 1 ]; then
        echo "файл"
    elif [ "$mod10" -ge 2 ] && [ "$mod10" -le 4 ]; then
        echo "файла"
    else
        echo "файлов"
    fi
}

# ---------------------------------------------------------------------------
# Подготовка: компилятор, SDK, временная папка.
# ---------------------------------------------------------------------------

if ! command -v swiftc >/dev/null 2>&1; then
    echo "ОШИБКА: нет swiftc, нужны Command Line Tools"
    exit 2
fi

SDK="${TYPECHECK_SDK:-$(xcrun --sdk macosx --show-sdk-path 2>/dev/null)}"
# Библиотеки Catalyst лежат в SDK macOS в папке System/iOSSupport
# (SDKSettings.json: SupportedTargets.iosmac.SystemPrefix).
CATALYST_FRAMEWORKS="$SDK/System/iOSSupport/System/Library/Frameworks"
CATALYST_SWIFT="$SDK/System/iOSSupport/usr/lib/swift"
VERSION_PLIST="$SDK/System/Library/CoreServices/SystemVersion.plist"
if [ -z "$SDK" ] || [ ! -d "$CATALYST_FRAMEWORKS/SwiftUI.framework" ] || [ ! -f "$VERSION_PLIST" ]; then
    echo "ОШИБКА: не найден SDK macOS с Mac Catalyst (${SDK:-путь пустой})"
    exit 2
fi

# plutil пишет свою ошибку (нет ключа) в обычный вывод, поэтому смотрим на код возврата.
if ! macos_version=$(plutil -extract ProductVersion raw "$VERSION_PLIST" 2>/dev/null); then
    macos_version="?"
fi
if ! catalyst_version=$(plutil -extract iOSSupportVersion raw "$VERSION_PLIST" 2>/dev/null); then
    catalyst_version=""
fi
catalyst_major=${catalyst_version%%.*}
case "$catalyst_version" in
    ''|*[!0-9.]*) catalyst_major=0 ;;
esac
if [ "$catalyst_major" -lt 17 ]; then
    echo "ОШИБКА: в SDK $SDK версия Mac Catalyst '${catalyst_version}', нужна 17 или новее"
    exit 2
fi
if [ "$catalyst_version" != "$EXPECTED_CATALYST" ]; then
    echo "ВНИМАНИЕ: SDK Mac Catalyst $catalyst_version, а Xcode 16.4 собирает с iOS SDK $EXPECTED_CATALYST; набор API может отличаться"
fi
echo "SDK: $SDK (macOS $macos_version, Mac Catalyst $catalyst_version), цель $TARGET, Swift 5 + strict-concurrency=complete"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/typecheck-apps.XXXXXX") || exit 2
trap 'rm -rf "${tmp:?}"' EXIT
# Драйвер swiftc при каждом вызове заводит в TMPDIR свою папку TemporaryDirectory.*
# и не удаляет её. Пусть они лежат в нашей папке и уходят вместе с ней.
# Кэш модулей от TMPDIR не зависит (он в .../C/, папке кэшей пользователя).
export TMPDIR="$tmp"
MODULES="$tmp/modules"
mkdir -p "$MODULES" || exit 2

# Все флаги, кроме вида работы (-typecheck или -emit-module) и имени модуля.
COMMON=(
    # Все файлы как библиотека: main.swift в проекте нет (К14), а одиночный файл
    # без флага разбирался бы как скрипт с другими правилами для глобальных переменных.
    -parse-as-library
    -target "$TARGET"
    -sdk "$SDK"
    # Библиотеки Catalyst: без них SwiftUI не находит View.
    -Fsystem "$CATALYST_FRAMEWORKS"
    -I "$CATALYST_SWIFT"
    # Как у целей: SWIFT_VERSION = 5.0, SWIFT_STRICT_CONCURRENCY = complete.
    -swift-version 5 -strict-concurrency=complete
    # Конфигурация Debug (XcodeGen: SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG).
    -D DEBUG
    # Диагностика строкой «путь:строка:столбец: error|warning: текст».
    -diagnostic-style llvm
)

# Вид работы для кода приложений (этапы 1 и 4): типы плюс обязательные проверки SIL,
# которые Xcode выполняет при любой сборке (в том числе Debug). Один процесс на весь
# модуль (-wmo), сам SIL не нужен (/dev/null). Для замен и контрактов хватает -typecheck.
APP_CHECK=(-emit-sil -wmo -o /dev/null)

failed=0

# Собирает в массив found отсортированный список .swift из перечисленных папок.
# Массив, а не строка: так переживут и пробелы в путях (bash 3.2 без mapfile).
collect_swift() {
    found=()
    local f
    while IFS= read -r f; do
        found+=("$f")
    done < <(for d in "$@"; do
                 if [ -d "$d" ]; then find "$d" -type f -name '*.swift'; fi
             done | LC_ALL=C sort)
}

# Выполняет команду, показывает её вывод и сохраняет его в журнал $1.
# Код возврата: код самой команды, а не tee.
run_logged() {
    local log=$1
    shift
    "$@" 2>&1 | tee "$log"
    return "${PIPESTATUS[0]}"
}

# Число предупреждений компилятора в коде приложений в журнале $1.
# Предупреждение в Shared/ считается на обоих этапах, как в Xcode,
# где Shared/ компилируется в обеих целях.
count_app_warnings() {
    grep -cE '^(iOS|Watch|Shared)/[^:]+:[0-9]+:[0-9]+: warning:' "$1" || true
}

# ---------------------------------------------------------------------------
# Этап 0. Правила кода.
# ---------------------------------------------------------------------------

echo "== 0. Правила кода (то, чего проверка через Catalyst не заметит) =="

rules_failed=0

# Печатает находки grep -Hn (строки «файл:строка:текст») как ошибки правила.
# $1 код правила, $2 почему нельзя; находки на входе.
report_rule() {
    local code=$1 why=$2 file lineno text
    while IFS=: read -r file lineno text; do
        # Пробелы в начале строки кода не нужны в сообщении.
        text="${text#"${text%%[![:space:]]*}"}"
        echo "ОШИБКА $code: $file:$lineno: «$text»: $why"
        rules_failed=1
    done
}

# Все import с атрибутами (@preconcurrency), уровнем доступа и видом (import struct X.Y).
IMPORT_RE='^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*((public|package|internal|fileprivate|private)[[:space:]]+)?import[[:space:]]+((typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+)?'
MODULE_END='([.;[:space:]]|$)'

collect_swift iOS Watch Shared
if [ "${#found[@]}" -gt 0 ]; then
    report_rule П1 "при проверке через Catalyst это условие истинно, а в приложении ложно: проверялся бы не тот код" \
        < <(grep -HnE 'targetEnvironment[[:space:]]*\([[:space:]]*macCatalyst' "${found[@]}")
fi

collect_swift Watch
if [ "${#found[@]}" -gt 0 ]; then
    report_rule П2 "при проверке такой блок выбрасывается, а в цели часов условие всегда истинно, значит не нужно" \
        < <(grep -HnE '(^|[^[:alnum:]_])os[[:space:]]*\([[:space:]]*watchOS[[:space:]]*\)' "${found[@]}")
    report_rule П3 "AppKit на часах нет, а UIKit урезан (нет UIDevice, UIApplication, UIScreen и многого другого), в Catalyst оба полные: проверка недоступное не заметит; отдельный импорт не нужен, имена UI* проверяет П6" \
        < <(grep -HnE "${IMPORT_RE}(UIKit|AppKit)${MODULE_END}" "${found[@]}")
    # WCSession.h, строки 61, 64, 67, 70, 73, 120, 157: __WATCHOS_UNAVAILABLE.
    report_rule П5 "этот член WatchConnectivity есть только на iPhone (WCSession.h, __WATCHOS_UNAVAILABLE), а в Catalyst доступен" \
        < <(grep -HnwE 'isPaired|isWatchAppInstalled|isComplicationEnabled|watchDirectoryURL|remainingComplicationUserInfoTransfers|transferCurrentComplicationUserInfo|sessionWatchStateDidChange' "${found[@]}")
    # В Catalyst `import SwiftUI` открывает и UIKit, поэтому без всякого import UIKit
    # код часов может взять UIDevice.current.batteryLevel вместо WKInterfaceDevice,
    # и проверка это пропустит. Разрешены только типы UIKit, которые есть на watchOS
    # (по документации Apple, «watchOS 2.0+»):
    #   UIColor  https://developer.apple.com/documentation/uikit/uicolor
    #   UIImage  https://developer.apple.com/documentation/uikit/uiimage
    #   UIFont   https://developer.apple.com/documentation/uikit/uifont
    # Новый тип добавлять сюда только со ссылкой, где в платформах есть watchOS.
    # UIKit (имя модуля) не считается: import ловит П3, а canImport(UIKit) на часах
    # истинно так же, как в Catalyst. Члены разрешённых типов правило не проверяет.
    report_rule П6 "тип UIKit или мост SwiftUI к UIKit, которого нет на watchOS (на часах разрешены только UIColor, UIImage, UIFont), а в Catalyst он есть" \
        < <(grep -HnE '(^|[^[:alnum:]_])UI[A-Z]' "${found[@]}" | awk '
            BEGIN { split("UIColor UIImage UIFont UIKit", a, " "); for (i in a) allowed[a[i]] = 1 }
            {
                # Текст строки без «файл:строка:», пробел в начале нужен как граница слова.
                text = $0
                sub(/^[^:]*:[0-9]+:/, "", text)
                text = " " text
                while (match(text, /[^A-Za-z0-9_]UI[A-Z][A-Za-z0-9_]*/)) {
                    name = substr(text, RSTART + 1, RLENGTH - 1)
                    text = substr(text, RSTART + RLENGTH)
                    if (!(name in allowed)) { print; next }
                }
            }')
    # При проверке через Catalyst действует только условие для iOS (Catalyst наследует
    # доступность от iOS), а на часах только условие для watchOS. Поэтому в коде часов
    # проверка версии должна называть обе платформы: if #available(iOS 18.0, watchOS 11.0, *).
    # Только watchOS: ложная ошибка проверки. Только iOS: на часах условие всегда
    # истинно (* значит «минимальная версия»), проверка пропустит API новее watchOS 10.
    report_rule П7 "проверка версии называет только одну из платформ iOS и watchOS: при проверке через Catalyst действует условие iOS, на часах условие watchOS, нужно указать обе" \
        < <(grep -HnE '(#available|#unavailable|@available)[[:space:]]*\(' "${found[@]}" \
            | grep -E '(^|[^[:alnum:]_])(iOS|watchOS)([^[:alnum:]_]|$)' \
            | grep -vE '(^|[^[:alnum:]_])iOS([^[:alnum:]_]).*(^|[^[:alnum:]_])watchOS([^[:alnum:]_]|$)|(^|[^[:alnum:]_])watchOS([^[:alnum:]_]).*(^|[^[:alnum:]_])iOS([^[:alnum:]_]|$)')
fi

collect_swift Shared
if [ "${#found[@]}" -gt 0 ]; then
    # Все import, кроме Foundation (строки «файл:строка:текст», поэтому ^ заменён префиксом).
    report_rule П4 "в Shared/ разрешён только import Foundation: чужой модуль сломал бы сборку часов или самотест" \
        < <(grep -HnE "$IMPORT_RE" "${found[@]}" | grep -vE "^[^:]*:[0-9]+:${IMPORT_RE#^}Foundation${MODULE_END}")
fi

if [ "$rules_failed" -eq 0 ]; then
    echo "Правила кода: нарушений нет"
else
    echo "ОШИБКА: нарушены правила кода (см. выше)"
    failed=1
fi

# ---------------------------------------------------------------------------
# Этап 1. iPhone.
# ---------------------------------------------------------------------------

echo "== 1. Типы iPhone: iOS/ + Shared/ (модуль $PHONE_MODULE) =="
phone_warnings=0
collect_swift iOS
if [ "${#found[@]}" -eq 0 ]; then
    echo "ОШИБКА: в iOS/ нет файлов .swift"
    failed=1
else
    collect_swift iOS Shared
    if run_logged "$tmp/phone.log" swiftc "${APP_CHECK[@]}" "${COMMON[@]}" -module-name "$PHONE_MODULE" "${found[@]}"; then
        phone_warnings=$(count_app_warnings "$tmp/phone.log")
        echo "iPhone: ${#found[@]} $(files_word "${#found[@]}"), ошибок нет, предупреждений $phone_warnings"
    else
        phone_warnings=$(count_app_warnings "$tmp/phone.log")
        echo "ОШИБКА: проверка типов iPhone нашла ошибки (см. выше)"
        failed=1
    fi
fi

# ---------------------------------------------------------------------------
# Этап 2. Замены для часов.
# ---------------------------------------------------------------------------

echo "== 2. Замены для часов ($SHIM_DIR) =="
watchkit_ok=0
shims_ok=0

# (а) Модуль-заменитель WatchKit во временную папку. library evolution: перечисление
# в нём должно вести себя как настоящее из Objective-C (см. WatchKit.swift).
if [ ! -f "$WATCHKIT_SHIM" ]; then
    echo "ОШИБКА: нет файла $WATCHKIT_SHIM"
elif swiftc -emit-module "${COMMON[@]}" -warnings-as-errors -enable-library-evolution \
        -module-name WatchKit -emit-module-path "$MODULES/WatchKit.swiftmodule" "$WATCHKIT_SHIM"; then
    watchkit_ok=1
else
    echo "ОШИБКА: модуль-заменитель WatchKit не собрался ($WATCHKIT_SHIM)"
fi

# (б) Замены в модуле часов одни, без кода часов: так их ошибки не смешаются с чужими.
if [ ! -f "$WATCH_SHIMS" ]; then
    echo "ОШИБКА: нет файла $WATCH_SHIMS"
elif swiftc -typecheck "${COMMON[@]}" -warnings-as-errors -module-name "$WATCH_MODULE" "$WATCH_SHIMS"; then
    shims_ok=1
else
    echo "ОШИБКА: замены не собрались ($WATCH_SHIMS)"
fi

if [ "$watchkit_ok" -eq 1 ] && [ "$shims_ok" -eq 1 ]; then
    echo "Замены: модуль WatchKit и WatchShims.swift собираются без предупреждений"
else
    failed=1
fi

# ---------------------------------------------------------------------------
# Этап 3. Сверка замен.
# ---------------------------------------------------------------------------

echo "== 3. Сверка замен с SDK (контракты) =="
contract_failed=0

# Сторож ожиданий. $1 файл, $2 выражение разрешённых ожиданий, $3 что разрешено.
# Печатает строки с неразрешёнными ожиданиями; код 1, если они есть или ожиданий нет.
check_expectations() {
    local file=$1 allowed=$2 what=$3 bad count
    if [ ! -f "$file" ]; then
        echo "ОШИБКА: нет файла $file"
        return 1
    fi
    # Убираем разрешённые ожидания; если в строке осталось «expected-», оно чужое.
    bad=$(sed -E "s/$allowed//g" "$file" | grep -n 'expected-')
    count=$(grep -oE "$allowed" "$file" | wc -l | tr -d ' ')
    if [ -n "$bad" ]; then
        echo "ОШИБКА: сторож ожиданий: в $file разрешены только $what, а здесь другое:"
        echo "$bad"
        return 1
    fi
    if [ "$count" -eq 0 ]; then
        echo "ОШИБКА: сторож ожиданий: в $file нет ни одного ожидания ($what)"
        return 1
    fi
    return 0
}

# (а) Сторож ожиданий контракта WatchShims.
guard_ok=0
if check_expectations "$WATCH_SHIMS_CONTRACT" "$SHIMS_EXPECT_RE" \
        "ожидания ошибки «is unavailable in Mac Catalyst» или «is unavailable in iOS»"; then
    guard_ok=1
else
    contract_failed=1
fi

# Сколько ошибок «недоступно» ожидается (число в ожидании или 1).
expected_unavailable=0
if [ "$guard_ok" -eq 1 ]; then
    while IFS= read -r expectation; do
        n=$(echo "$expectation" | sed -nE 's/^expected-error ([0-9]+) .*/\1/p')
        expected_unavailable=$((expected_unavailable + ${n:-1}))
    done < <(grep -oE "$SHIMS_EXPECT_RE" "$WATCH_SHIMS_CONTRACT")
fi

# (б) Проход А: контракт против настоящего SDK, без замен. -verify требует, чтобы
# диагностика совпала с ожиданиями точно: ни лишних, ни недостающих.
if [ "$guard_ok" -eq 1 ]; then
    if swiftc -typecheck "${COMMON[@]}" -Xfrontend -verify -module-name "$CONTRACT_MODULE" "$WATCH_SHIMS_CONTRACT"; then
        echo "Проход А: $expected_unavailable ожиданий «unavailable» совпали с SDK, других ошибок и предупреждений нет"
    else
        echo "ОШИБКА: проход А: контракт $WATCH_SHIMS_CONTRACT не сходится с настоящим SDK (см. выше)"
        contract_failed=1
    fi
else
    echo "ОШИБКА: проход А пропущен: ожидания контракта не прошли сторож"
fi

# (в) Проход Б: тот же контракт вместе с заменами, должен пройти чисто.
if [ "$shims_ok" -eq 1 ] && [ -f "$WATCH_SHIMS_CONTRACT" ]; then
    if swiftc -typecheck "${COMMON[@]}" -warnings-as-errors -module-name "$CONTRACT_MODULE" \
            "$WATCH_SHIMS" "$WATCH_SHIMS_CONTRACT"; then
        echo "Проход Б: контракт собирается с заменами без ошибок и предупреждений"
    else
        echo "ОШИБКА: проход Б: контракт не сходится с заменами $WATCH_SHIMS (см. выше)"
        contract_failed=1
    fi
else
    echo "ОШИБКА: проход Б пропущен: замены не собрались"
    contract_failed=1
fi

# (г) Контракт WatchKit: только с модулем-заменителем (настоящего нет), в режиме -verify.
if ! check_expectations "$WATCHKIT_CONTRACT" "$WATCHKIT_EXPECT_RE" \
        "ожидания предупреждения о switch без @unknown default и его пояснения"; then
    contract_failed=1
elif [ "$watchkit_ok" -eq 1 ]; then
    if swiftc -typecheck "${COMMON[@]}" -Xfrontend -verify -I "$MODULES" -module-name "$CONTRACT_MODULE" "$WATCHKIT_CONTRACT"; then
        echo "Контракт WatchKit: собирается с модулем-заменителем, диагностика как ожидалась"
    else
        echo "ОШИБКА: контракт WatchKit не сходится с модулем-заменителем (см. выше)"
        contract_failed=1
    fi
else
    echo "ОШИБКА: контракт WatchKit пропущен: модуль-заменитель не собрался"
    contract_failed=1
fi


# (д) Сторож полноты: каждое объявление замены упомянуто в коде своего контракта.
# Проходы А и Б сверяют только то, чем контракт пользуется. Член, добавленный в замену
# без строки контракта (например, свойство, которого в SDK нет), прошёл бы оба прохода,
# а код часов с ним прошёл бы проверку и не собрался в Xcode.
#
# Имена объявлений файла замен $1, по одному в строке: типы, члены, случаи перечислений
# и внешние метки параметров инициализаторов и методов (метки ловят новую перегрузку
# старого имени). Комментарии отбрасываются; объявления под @available(*, unavailable)
# пропускаются: такие повторяют NS_UNAVAILABLE из заголовка, и пользоваться ими нельзя.
shim_declared_names() {
    sed -E 's://.*$::' "$1" | awk '
        function count(s, c,   n, i) {
            n = 0
            for (i = 1; i <= length(s); i++) if (substr(s, i, 1) == c) n++
            return n
        }
        function emit(name) {
            if (name ~ /^[A-Za-z_][A-Za-z0-9_]*$/ && name != "_" && !(name in keyword)) print name
        }
        # Внешние метки из списка параметров, который начинается с «(» в строке s.
        function emit_labels(s,   start, depth, i, c, param, words) {
            start = index(s, "(")
            if (start == 0) return
            depth = 0
            param = ""
            for (i = start; i <= length(s); i++) {
                c = substr(s, i, 1)
                if (c == "(") { depth++; if (depth == 1) continue }
                if (c == ")") { depth--; if (depth == 0) break }
                if (depth == 1 && c == ",") { emit_label(param); param = ""; continue }
                param = param c
            }
            emit_label(param)
        }
        # Метка это первое слово параметра до двоеточия («by stride: V.Stride?» -> by).
        function emit_label(param,   words) {
            if (index(param, ":") == 0) return
            param = substr(param, 1, index(param, ":") - 1)
            if (split(param, words, /[[:space:]]+/) == 0) return
            emit(words[1] == "" ? words[2] : words[1])
        }
        BEGIN {
            n = split("func var let class enum struct protocol typealias actor case init", k, " ")
            for (i = 1; i <= n; i++) keyword[k[i]] = 1
            n = split("static open public override convenience nonisolated weak final private fileprivate internal mutating", k, " ")
            for (i = 1; i <= n; i++) keyword[k[i]] = 1
        }
        {
            # Список параметров на нескольких строках склеивается в одну.
            buf = (pending ? buf " " $0 : $0)
            if (count(buf, "(") > count(buf, ")")) { pending = 1; next }
            pending = 0
            line = " " buf
            buf = ""
            if (line ~ /@available\([[:space:]]*\*[[:space:]]*,[[:space:]]*unavailable[[:space:]]*\)/) {
                skip = 1
                sub(/@available\([^)]*\)/, "", line)
            }
            if (line !~ /[^A-Za-z0-9_](func|var|let|class|enum|struct|protocol|typealias|actor|case|init)([^A-Za-z0-9_]|$)/) next
            if (skip) { skip = 0; next }

            # Имя после ключевого слова. «class func current» даёт сначала «func»
            # (ключевое слово, пропускается), потом «current».
            t = line
            while (match(t, /[^A-Za-z0-9_](func|var|let|class|enum|struct|protocol|typealias|actor)[[:space:]]+[A-Za-z_][A-Za-z0-9_]*/)) {
                n = split(substr(t, RSTART + 1, RLENGTH - 1), w, /[[:space:]]+/)
                if (w[n] in keyword) {
                    t = substr(t, RSTART + 1 + length(w[1]))
                } else {
                    emit(w[n])
                    t = substr(t, RSTART + RLENGTH)
                }
            }
            # Случаи перечисления: «case a, b = 2».
            if (match(line, /[^A-Za-z0-9_]case[[:space:]]+/)) {
                n = split(substr(line, RSTART + RLENGTH), w, ",")
                for (i = 1; i <= n; i++) {
                    sub(/^[[:space:]]+/, "", w[i])
                    sub(/[^A-Za-z0-9_].*$/, "", w[i])
                    emit(w[i])
                }
            }
            # Метки параметров инициализатора или метода.
            if (match(line, /[^A-Za-z0-9_](init[?!]?[[:space:]]*|func[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]*(<[^(]*>)?[[:space:]]*)\(/)) {
                emit_labels(substr(line, RSTART))
            }
        }'
}

# Печатает имена объявлений замены $1, которых нет в коде контракта $2; код 1, если такие есть.
check_shim_coverage() {
    local shim=$1 contract=$2 code="$tmp/contract-code.swift" name missing=""
    if [ ! -f "$shim" ] || [ ! -f "$contract" ]; then
        echo "ОШИБКА: сторож полноты: нет файла $shim или $contract"
        return 1
    fi
    # Код контракта без комментариев, в файл: grep -q по файлу, а не по каналу из printf
    # (grep -q закрывает канал на первом совпадении, printf получил бы SIGPIPE,
    # и с pipefail найденное имя считалось бы ненайденным).
    sed -E 's://.*$::' "$contract" > "$code" || return 1
    shim_names=0
    while IFS= read -r name; do
        shim_names=$((shim_names + 1))
        if ! grep -qw -- "$name" "$code"; then
            missing="$missing $name"
        fi
    done < <(shim_declared_names "$shim" | LC_ALL=C sort -u)
    if [ "$shim_names" -eq 0 ]; then
        echo "ОШИБКА: сторож полноты: в $shim не найдено ни одного объявления"
        return 1
    fi
    if [ -n "$missing" ]; then
        echo "ОШИБКА: сторож полноты: в $shim есть объявления, которых не касается контракт $contract:$missing"
        echo "  Замена добавляется только вместе со строками контракта, иначе её не с чем сверить."
        return 1
    fi
    return 0
}

coverage_ok=1
coverage_summary=""
for pair in "$WATCH_SHIMS:$WATCH_SHIMS_CONTRACT" "$WATCHKIT_SHIM:$WATCHKIT_CONTRACT"; do
    if check_shim_coverage "${pair%%:*}" "${pair#*:}"; then
        coverage_summary="$coverage_summary, $(basename "${pair%%:*}") $shim_names"
    else
        coverage_ok=0
        contract_failed=1
    fi
done
if [ "$coverage_ok" -eq 1 ]; then
    echo "Сторож полноты: все имена из замен есть в контрактах (${coverage_summary#, })"
fi

if [ "$contract_failed" -eq 0 ]; then
    echo "Сверка замен: $expected_unavailable ожиданий «unavailable» совпали с SDK, контракты собираются с заменами"
else
    echo "ОШИБКА: сверка замен не прошла (см. выше)"
    failed=1
fi

# ---------------------------------------------------------------------------
# Этап 4. Часы.
# ---------------------------------------------------------------------------

echo "== 4. Типы часов: Watch/ + Shared/ + замены (модуль $WATCH_MODULE) =="
watch_warnings=0
collect_swift Watch
if [ "${#found[@]}" -eq 0 ]; then
    echo "ОШИБКА: в Watch/ нет файлов .swift"
    failed=1
elif [ "$watchkit_ok" -ne 1 ] || [ "$shims_ok" -ne 1 ]; then
    echo "ОШИБКА: пропущено: замены не собрались (этап 2)"
    failed=1
else
    collect_swift Watch Shared
    watch_count=${#found[@]}
    if run_logged "$tmp/watch.log" swiftc "${APP_CHECK[@]}" "${COMMON[@]}" -I "$MODULES" -module-name "$WATCH_MODULE" \
            "${found[@]}" "$WATCH_SHIMS"; then
        watch_warnings=$(count_app_warnings "$tmp/watch.log")
        echo "Часы: $watch_count $(files_word "$watch_count") (+1 замена), ошибок нет, предупреждений $watch_warnings"
    else
        watch_warnings=$(count_app_warnings "$tmp/watch.log")
        echo "ОШИБКА: проверка типов часов нашла ошибки (см. выше)"
        failed=1
    fi
fi

# ---------------------------------------------------------------------------
# Итог.
# ---------------------------------------------------------------------------

total_warnings=$((phone_warnings + watch_warnings))
if [ "$failed" -ne 0 ]; then
    echo "typecheck-apps: есть ошибки"
    exit 1
fi
if [ "$warnings_as_errors" -eq 1 ] && [ "$total_warnings" -gt 0 ]; then
    echo "typecheck-apps: предупреждения считаются ошибками ($total_warnings)"
    exit 1
fi
echo "typecheck-apps: ошибок нет, предупреждений в коде приложений: $total_warnings"
exit 0
