#!/bin/bash
# Проверка приложений для iPhone и часов без Xcode.
# Это не сборка: SDK iOS и watchOS без Xcode нет, поэтому здесь только то,
# что можно проверить на голом Mac:
#   1) синтаксис Swift (swiftc -parse: только разбор текста, без типов и модулей);
#   2) правильность plist (plutil -lint) для Info.plist и файлов прав;
#   3) согласованность project.yml, xcconfig и plist (scripts/check_apps_config.py);
#   4) типы Swift через Mac Catalyst (scripts/typecheck-apps.sh): неверные имена,
#      сигнатуры, типы, API новее iOS 17 без if #available. Не ловит API, которых нет
#      на watchOS, но есть в iOS, и различия версий watchOS и iOS; это увидит только
#      сборка в Xcode (docs/defense/apps-setup.md, раздел 5).
# Выполняются все четыре этапа, даже если первый упал, чтобы видеть все ошибки сразу.
# Код выхода 0: ошибок нет, 1: есть ошибки.
# Скрипт ничего не пишет в репозиторий и не использует git, поэтому его копия
# во временной папке проверяет копию проекта (так делается мутационная проверка).
set -uo pipefail
cd "$(dirname "$0")/.."

APP_DIRS="iOS Watch"
failed=0

# Русское окончание для «N файлов».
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

for dir in $APP_DIRS; do
    if [ ! -d "$dir" ]; then
        echo "ОШИБКА: нет папки $dir"
        failed=1
    fi
done

# Собирает в массив found отсортированный список файлов из папок приложений.
# Аргументы: условие find для имени (например -name '*.swift').
# Массив, а не строка: так переживут и пробелы в путях (bash 3.2 без mapfile).
collect() {
    found=()
    local f
    while IFS= read -r f; do
        found+=("$f")
    done < <(for d in $APP_DIRS; do
                 if [ -d "$d" ]; then find "$d" -type f \( "$@" \); fi
             done | LC_ALL=C sort)
}

echo "== 1. Синтаксис Swift (swiftc -parse) =="
collect -name '*.swift'
if [ "${#found[@]}" -eq 0 ]; then
    echo "ОШИБКА: в $APP_DIRS нет файлов .swift"
    failed=1
elif swiftc -parse "${found[@]}"; then
    echo "Синтаксис Swift: ${#found[@]} $(files_word "${#found[@]}")"
else
    echo "ОШИБКА: swiftc -parse нашёл синтаксические ошибки (см. выше)"
    failed=1
fi

echo "== 2. Plist (plutil -lint) =="
collect -name '*.plist' -o -name '*.entitlements'
if [ "${#found[@]}" -eq 0 ]; then
    echo "ОШИБКА: в $APP_DIRS нет файлов .plist и .entitlements"
    failed=1
elif plutil -lint "${found[@]}"; then
    echo "Plist: ${#found[@]} $(files_word "${#found[@]}")"
else
    echo "ОШИБКА: plutil -lint нашёл ошибки (см. выше)"
    failed=1
fi

echo "== 3. Настройки проекта (check_apps_config.py) =="
# -B: не писать __pycache__ в репозиторий. Без -I: PyYAML в пользовательских site-packages.
if ! python3 -B scripts/check_apps_config.py; then
    failed=1
fi

echo "== 4. Проверка типов (typecheck-apps.sh) =="
# Путь от корня, куда скрипт уже перешёл: так копия проверяет копию.
if ! ./scripts/typecheck-apps.sh; then
    failed=1
fi

if [ "$failed" -eq 0 ]; then
    echo "check-apps: ошибок нет"
    exit 0
else
    echo "check-apps: есть ошибки"
    exit 1
fi
