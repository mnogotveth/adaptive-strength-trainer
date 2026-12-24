"""Проверка согласованности настроек приложений без Xcode.

Сверяет project.yml (XcodeGen), Config/*.xcconfig, оба Info.plist и оба файла
прав (entitlements) с решениями из docs/defense/apps-setup.md.
Зачем: Xcode не установлен, и ошибку в настройках иначе увидим только на первой
сборке или, хуже, при подписи и установке на часы.

Запуск: python3 -B scripts/check_apps_config.py (обычно через scripts/check-apps.sh).
Python 3.9, только стандартная библиотека и PyYAML. Без -I: PyYAML лежит
в пользовательских site-packages, и -I его скрывает.
Код выхода 1, если хоть одна проверка нашла ошибку.
"""

import os
import plistlib
import re
import sys

try:
    import yaml
except ImportError:
    print("ОШИБКА: нужен модуль PyYAML (python3 -m pip install --user pyyaml)")
    sys.exit(1)


# Корень репозитория: родитель папки scripts/. Так копия скрипта во временной
# папке проверяет копию проекта, а не репозиторий.
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ---------------------------------------------------------------------------
# Ожидаемые значения. Откуда: требования проекта (Xcode 16.4, минимальные iOS 17.0 и
# watchOS 10.0) и постановка 102 (имена целей, пути, ключи, режим Swift).
# ---------------------------------------------------------------------------

PROJECT_FILE = "project.yml"
XCODE_VERSION = "16.4"
PROJECT_FORMAT = "xcode16_0"
MIN_XCODEGEN_VERSION = "2.48.0"
DEPLOYMENT_TARGET = {"iOS": "17.0", "watchOS": "10.0"}
# Язык разработки: тексты интерфейса по-русски (постановка 102, п. 3.5).
DEVELOPMENT_LANGUAGE = "ru"
# Info.plist пишем своими файлами, Xcode их не генерирует (постановка 102, п. 3.7).
# Строка "NO": без кавычек YAML (PyYAML) читает NO как логическое False.
GENERATE_INFOPLIST = "NO"

PHONE = "TrainerPhone"
WATCH = "TrainerWatch"
TARGETS = {
    PHONE: {
        "type": "application",
        "platform": "iOS",
        "sources": {"iOS", "Shared"},
        "bundle_id": "$(BASE_BUNDLE_ID)",
        "info_plist": "iOS/Info.plist",
        "entitlements": "iOS/TrainerPhone.entitlements",
    },
    WATCH: {
        "type": "application",
        "platform": "watchOS",
        "sources": {"Watch", "Shared"},
        # Bundle ID часов обязан начинаться с bundle ID приложения iPhone.
        "bundle_id": "$(BASE_BUNDLE_ID).watchkitapp",
        "info_plist": "Watch/Info.plist",
        "entitlements": "Watch/TrainerWatch.entitlements",
    },
}
# Bundle ID приложения iPhone, его же часы называют компаньоном.
COMPANION_BUNDLE_ID = "$(BASE_BUNDLE_ID)"
PHONE_DEVICE_FAMILY = "1"

# Ключи, которые делают минимальную версию у цели своей, а не общей.
TARGET_DEPLOYMENT_KEYS = ("supportedDestinations", "deploymentTarget")
DEPLOYMENT_SETTINGS = ("IPHONEOS_DEPLOYMENT_TARGET", "WATCHOS_DEPLOYMENT_TARGET")

# Внутри settings XcodeGen понимает только эти ключи, если есть base
# (простые ключи рядом с base молча игнорируются, ProjectSpec.md).
SETTINGS_KEYS = {"base", "configs", "groups"}

# Ключи с командой подписи: её место только в личном Config/Local.xcconfig.
# DevelopmentTeam это атрибут цели XcodeGen, он тоже попал бы в project.pbxproj.
TEAM_KEYS = {"DEVELOPMENT_TEAM", "DevelopmentTeam"}

# Настройки, которые задаются один раз на проект и одинаковы у обеих целей: версии
# (у часов и iPhone должны совпадать), режим Swift, отказ от генерации Info.plist.
SWIFT_VERSION = "5.0"
SWIFT_STRICT_CONCURRENCY = "complete"
PROJECT_WIDE_SETTINGS = (
    "MARKETING_VERSION",
    "CURRENT_PROJECT_VERSION",
    "SWIFT_VERSION",
    "SWIFT_STRICT_CONCURRENCY",
    "GENERATE_INFOPLIST_FILE",
)

SIGNING_XCCONFIG = "Config/Signing.xcconfig"
LOCAL_XCCONFIG_EXAMPLE = "Config/Local.xcconfig.example"
LOCAL_XCCONFIG_IGNORE_LINE = "Config/Local.xcconfig"
INCLUDE_LINE = '#include? "Local.xcconfig"'
BUNDLE_ID_RE = re.compile(r"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+){2,}$")

HEALTHKIT_KEY = "com.apple.developer.healthkit"

# Ключи CFBundle*, значения которых должны подставляться из настроек сборки.
BUNDLE_KEYS = {
    "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
    "CFBundleExecutable": "$(EXECUTABLE_NAME)",
    "CFBundlePackageType": "APPL",
    "CFBundleShortVersionString": "$(MARKETING_VERSION)",
    "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
    "CFBundleDevelopmentRegion": "$(DEVELOPMENT_LANGUAGE)",
}

CYRILLIC_RE = re.compile(r"[А-Яа-яЁё]")
MAIN_ATTRIBUTE_RE = re.compile(r"^\s*@main\b", re.MULTILINE)
APP_DIRS = ("iOS", "Watch")
SHARED_DIR = "Shared"
TOTAL_CHECKS = 14


# ---------------------------------------------------------------------------
# Чтение файлов. Ошибка чтения не роняет скрипт: она запоминается и становится
# ошибкой той проверки, которой файл нужен.
# ---------------------------------------------------------------------------

class Problem(Exception):
    """Проверку нельзя продолжить (файл не прочитан, не та структура)."""


def path(rel):
    return os.path.join(ROOT, rel)


def one_line(text):
    return " ".join(str(text).split())


_cache = {}


def load_project():
    if "project" not in _cache:
        try:
            with open(path(PROJECT_FILE), encoding="utf-8") as f:
                _cache["project"] = (yaml.safe_load(f), None)
        except FileNotFoundError:
            _cache["project"] = (None, "нет файла " + PROJECT_FILE)
        except yaml.YAMLError as e:
            _cache["project"] = (None, "YAML не разобран: " + one_line(e))
    return _cache["project"]


def project():
    """Словарь project.yml или Problem, если файл не прочитан (это ловит К1)."""
    data, error = load_project()
    if error is not None:
        raise Problem(PROJECT_FILE + " не прочитан (см. К1)")
    if not isinstance(data, dict):
        raise Problem(PROJECT_FILE + " не словарь (см. К1)")
    return data


def load_plist(rel):
    key = "plist:" + rel
    if key not in _cache:
        try:
            with open(path(rel), "rb") as f:
                _cache[key] = (plistlib.load(f), None)
        except FileNotFoundError:
            _cache[key] = (None, "нет файла " + rel)
        except Exception as e:  # plistlib бросает разные исключения на битый XML
            _cache[key] = (None, rel + " не разобран: " + one_line(e))
    data, error = _cache[key]
    if error is not None:
        raise Problem(error)
    if not isinstance(data, dict):
        raise Problem(rel + ": верхний уровень не словарь")
    return data


def read_text(rel):
    try:
        with open(path(rel), encoding="utf-8") as f:
            return f.read()
    except FileNotFoundError:
        raise Problem("нет файла " + rel)


def targets():
    t = project().get("targets")
    if not isinstance(t, dict):
        raise Problem("targets не словарь")
    return t


def target(name):
    t = targets().get(name)
    if not isinstance(t, dict):
        raise Problem("нет цели " + name)
    return t


def settings_base(owner, where):
    """settings.base цели или проекта (пустой словарь, если settings нет)."""
    settings = owner.get("settings")
    if settings is None:
        return {}
    if not isinstance(settings, dict):
        raise Problem(where + ": settings не словарь")
    base = settings.get("base", {})
    if not isinstance(base, dict):
        raise Problem(where + ": settings.base не словарь")
    return base


def all_setting_names(owner):
    """Имена настроек из base и из всех configs (переопределение в любом месте)."""
    names = set()
    settings = owner.get("settings")
    if not isinstance(settings, dict):
        return names
    base = settings.get("base")
    if isinstance(base, dict):
        names.update(base.keys())
    configs = settings.get("configs")
    if isinstance(configs, dict):
        for cfg in configs.values():
            if isinstance(cfg, dict):
                names.update(cfg.keys())
    return names


def has_cyrillic(value):
    return isinstance(value, str) and CYRILLIC_RE.search(value) is not None


def swift_files(rel_dir):
    found = []
    for dirpath, _dirs, files in os.walk(path(rel_dir)):
        for name in files:
            if name.endswith(".swift"):
                found.append(os.path.join(dirpath, name))
    return sorted(found)


def rel(p):
    return os.path.relpath(p, ROOT)


# ---------------------------------------------------------------------------
# Проверки. Каждая возвращает список найденных ошибок (пустой: всё в порядке).
# ---------------------------------------------------------------------------

def k1():
    """project.yml читается и это словарь с name, options, targets."""
    data, error = load_project()
    if error is not None:
        return [error]
    if not isinstance(data, dict):
        return [PROJECT_FILE + ": верхний уровень не словарь"]
    return ["нет ключа " + k for k in ("name", "options", "targets") if k not in data]


def k2():
    """options: версия Xcode, формат проекта, версия XcodeGen, язык, минимальные версии ОС."""
    errors = []
    options = project().get("options")
    if not isinstance(options, dict):
        raise Problem("options не словарь")
    expected = {
        "xcodeVersion": XCODE_VERSION,
        "projectFormat": PROJECT_FORMAT,
        "minimumXcodeGenVersion": MIN_XCODEGEN_VERSION,
        "developmentLanguage": DEVELOPMENT_LANGUAGE,
    }
    for key, want in expected.items():
        got = options.get(key)
        # Строгое сравнение со строкой: версия без кавычек станет числом.
        if not (isinstance(got, str) and got == want):
            errors.append("options.%s = %r, ожидалась строка %r" % (key, got, want))
    got = options.get("deploymentTarget")
    # Сравнение словарей учитывает тип: число 10.0 не равно строке "10.0".
    if got != DEPLOYMENT_TARGET:
        errors.append("options.deploymentTarget = %r, ожидалось %r" % (got, DEPLOYMENT_TARGET))
    return errors


def k3():
    """Ровно две цели нужных типов и платформ, без своих минимальных версий."""
    errors = []
    names = set(targets().keys())
    if names != set(TARGETS):
        errors.append("цели %s, ожидались %s" % (sorted(names), sorted(TARGETS)))
    for name, want in TARGETS.items():
        try:
            t = target(name)
        except Problem as e:
            errors.append(str(e))
            continue
        for key in ("type", "platform"):
            if t.get(key) != want[key]:
                errors.append("%s.%s = %r, ожидалось %r" % (name, key, t.get(key), want[key]))
        for key in TARGET_DEPLOYMENT_KEYS:
            if key in t:
                errors.append("%s: свой %s (минимальные версии только в options)" % (name, key))
        for key in DEPLOYMENT_SETTINGS:
            if key in all_setting_names(t):
                errors.append("%s: в settings есть %s" % (name, key))
    return errors


def k4():
    """Приложение iPhone зависит от часов и встраивает их в Embed Watch Content."""
    deps = target(PHONE).get("dependencies")
    if not isinstance(deps, list):
        return ["у %s нет списка dependencies" % PHONE]
    watch_deps = [d for d in deps if isinstance(d, dict) and d.get("target") == WATCH]
    if not watch_deps:
        return ["%s не зависит от %s" % (PHONE, WATCH)]
    errors = []
    for d in watch_deps:
        if d.get("embed", True) is not True:
            errors.append("зависимость %s: embed = %r, часы не встроятся" % (WATCH, d.get("embed")))
        if "copy" in d:
            errors.append("зависимость %s: своя фаза copy заменит Embed Watch Content" % WATCH)
    return errors


def k5():
    """Исходники целей: свои папки и Shared, папки есть, в Shared только .swift."""
    errors = []
    for name, want in TARGETS.items():
        try:
            sources = target(name).get("sources")
        except Problem as e:
            errors.append(str(e))
            continue
        if not isinstance(sources, list):
            errors.append("%s.sources не список" % name)
            continue
        paths = []
        for s in sources:
            if isinstance(s, str):
                paths.append(s)
            elif isinstance(s, dict) and isinstance(s.get("path"), str):
                paths.append(s["path"])
            else:
                errors.append("%s.sources: непонятный элемент %r" % (name, s))
        normalized = {p.rstrip("/") for p in paths}
        if normalized != want["sources"]:
            errors.append("%s.sources = %s, ожидалось %s" % (name, sorted(normalized), sorted(want["sources"])))
        for p in sorted(normalized):
            if not os.path.isdir(path(p)):
                errors.append("%s.sources: нет папки %s" % (name, p))
    if os.path.isdir(path(SHARED_DIR)):
        for dirpath, _dirs, files in os.walk(path(SHARED_DIR)):
            for f in sorted(files):
                if f == ".DS_Store" or f.endswith(".swift"):
                    continue
                # Любой другой файл попал бы в приложение как ресурс.
                errors.append("в %s не .swift файл: %s" % (SHARED_DIR, rel(os.path.join(dirpath, f))))
    return errors


def k6():
    """settings без простых ключей; bundle ID, Info.plist и права целей."""
    errors = []
    owners = [("проект", project())]
    for name in TARGETS:
        try:
            owners.append((name, target(name)))
        except Problem as e:
            errors.append(str(e))
    for where, owner in owners:
        settings = owner.get("settings")
        if settings is None:
            continue
        if not isinstance(settings, dict):
            errors.append("%s: settings не словарь" % where)
            continue
        extra = sorted(set(settings) - SETTINGS_KEYS)
        if extra:
            errors.append("%s: в settings ключи %s, XcodeGen их проигнорирует" % (where, extra))
    for name, want in TARGETS.items():
        try:
            base = settings_base(target(name), name)
        except Problem as e:
            errors.append(str(e))
            continue
        checks = [
            ("PRODUCT_BUNDLE_IDENTIFIER", want["bundle_id"]),
            ("INFOPLIST_FILE", want["info_plist"]),
            ("CODE_SIGN_ENTITLEMENTS", want["entitlements"]),
        ]
        if name == PHONE:
            checks.append(("TARGETED_DEVICE_FAMILY", PHONE_DEVICE_FAMILY))
        for key, value in checks:
            if base.get(key) != value:
                errors.append("%s: %s = %r, ожидалось %r" % (name, key, base.get(key), value))
        for file_rel in (want["info_plist"], want["entitlements"]):
            if not os.path.isfile(path(file_rel)):
                errors.append("%s: нет файла %s" % (name, file_rel))
    return errors


def find_keys(node, keys, trail="project.yml"):
    """Все места в дереве YAML, где встречается ключ из keys."""
    found = []
    if isinstance(node, dict):
        for k, v in node.items():
            here = "%s.%s" % (trail, k)
            if k in keys:
                found.append(here)
            found.extend(find_keys(v, keys, here))
    elif isinstance(node, list):
        for i, v in enumerate(node):
            found.extend(find_keys(v, keys, "%s[%d]" % (trail, i)))
    return found


def k7():
    """Команды подписи нет в project.yml (иначе она в git и перекроет Local.xcconfig)."""
    return ["команда подписи в %s" % where for where in find_keys(project(), TEAM_KEYS)]


def k8():
    """Версии, режим Swift и GENERATE_INFOPLIST_FILE один раз на проект, цели их не переопределяют."""
    errors = []
    base = settings_base(project(), "проект")
    for key in ("MARKETING_VERSION", "CURRENT_PROJECT_VERSION"):
        value = base.get(key)
        if not (isinstance(value, str) and value.strip()):
            errors.append("проект: %s = %r, нужна непустая строка" % (key, value))
    for key, want in (("SWIFT_VERSION", SWIFT_VERSION), ("SWIFT_STRICT_CONCURRENCY", SWIFT_STRICT_CONCURRENCY)):
        if base.get(key) != want:
            errors.append("проект: %s = %r, ожидалось %r" % (key, base.get(key), want))
    generate = base.get("GENERATE_INFOPLIST_FILE")
    if isinstance(generate, bool):
        # NO без кавычек YAML читает как False, YES как True.
        errors.append("проект: GENERATE_INFOPLIST_FILE = %r (логическое значение), писать в кавычках: %r"
                      % (generate, GENERATE_INFOPLIST))
    elif generate != GENERATE_INFOPLIST:
        errors.append("проект: GENERATE_INFOPLIST_FILE = %r, ожидалась строка %r" % (generate, GENERATE_INFOPLIST))
    for name in TARGETS:
        try:
            overridden = sorted(set(PROJECT_WIDE_SETTINGS) & all_setting_names(target(name)))
        except Problem as e:
            errors.append(str(e))
            continue
        if overridden:
            errors.append("%s переопределяет %s (эти настройки задаются один раз на проект)" % (name, overridden))
    return errors


def xcconfig_code_lines(text):
    """Строки xcconfig без комментариев // (в комментариях имя настройки допустимо)."""
    return [line.split("//", 1)[0].rstrip() for line in text.splitlines()]


def k9():
    """xcconfig подключён, задаёт BASE_BUNDLE_ID и подпись, команда только в личном файле."""
    errors = []
    config_files = project().get("configFiles")
    if not isinstance(config_files, dict):
        errors.append("нет configFiles у проекта")
    else:
        for cfg in ("Debug", "Release"):
            if config_files.get(cfg) != SIGNING_XCCONFIG:
                errors.append("configFiles.%s = %r, ожидалось %r" % (cfg, config_files.get(cfg), SIGNING_XCCONFIG))
    try:
        lines = xcconfig_code_lines(read_text(SIGNING_XCCONFIG))
    except Problem as e:
        errors.append(str(e))
        lines = None
    if lines is not None:
        bundle = [re.match(r"^\s*BASE_BUNDLE_ID\s*=\s*(\S*)\s*$", l) for l in lines]
        bundle = [m.group(1) for m in bundle if m]
        if len(bundle) != 1 or not BUNDLE_ID_RE.match(bundle[0]):
            errors.append("%s: BASE_BUNDLE_ID = %r, нужен один обратный домен" % (SIGNING_XCCONFIG, bundle))
        if not any(re.match(r"^\s*CODE_SIGN_STYLE\s*=\s*Automatic\s*$", l) for l in lines):
            errors.append("%s: нет строки CODE_SIGN_STYLE = Automatic" % SIGNING_XCCONFIG)
        if INCLUDE_LINE not in lines:
            errors.append("%s: нет строки %s" % (SIGNING_XCCONFIG, INCLUDE_LINE))
        if any(re.search(r"\bDEVELOPMENT_TEAM\b", l) for l in lines):
            errors.append("%s: в нём DEVELOPMENT_TEAM (команда должна быть только в Local.xcconfig)" % SIGNING_XCCONFIG)
    try:
        example = xcconfig_code_lines(read_text(LOCAL_XCCONFIG_EXAMPLE))
        if not any(re.match(r"^\s*DEVELOPMENT_TEAM\s*=", l) for l in example):
            errors.append("%s: нет строки DEVELOPMENT_TEAM = ..." % LOCAL_XCCONFIG_EXAMPLE)
    except Problem as e:
        errors.append(str(e))
    try:
        ignored = [l.strip() for l in read_text(".gitignore").splitlines()]
        if LOCAL_XCCONFIG_IGNORE_LINE not in ignored:
            errors.append(".gitignore: нет строки %s" % LOCAL_XCCONFIG_IGNORE_LINE)
    except Problem as e:
        errors.append(str(e))
    return errors


def k10():
    """Info.plist часов: одна цель, компаньон, фоновая тренировка, тексты разрешений."""
    errors = []
    info = load_plist(TARGETS[WATCH]["info_plist"])
    if info.get("WKApplication") is not True:
        errors.append("WKApplication = %r, ожидалось true" % info.get("WKApplication"))
    if "WKWatchKitApp" in info:
        errors.append("есть WKWatchKitApp (старая схема с расширением)")
    if info.get("WKCompanionAppBundleIdentifier") != COMPANION_BUNDLE_ID:
        errors.append("WKCompanionAppBundleIdentifier = %r, ожидалось %r"
                      % (info.get("WKCompanionAppBundleIdentifier"), COMPANION_BUNDLE_ID))
    if info.get("WKRunsIndependentlyOfCompanionApp") is not False:
        errors.append("WKRunsIndependentlyOfCompanionApp = %r, ожидалось false"
                      % info.get("WKRunsIndependentlyOfCompanionApp"))
    modes = info.get("WKBackgroundModes")
    if not (isinstance(modes, list) and "workout-processing" in modes):
        errors.append("WKBackgroundModes = %r, нужен список с workout-processing" % (modes,))
    for key in ("NSHealthShareUsageDescription", "NSHealthUpdateUsageDescription", "NSMotionUsageDescription"):
        if not has_cyrillic(info.get(key)):
            errors.append("%s пустой или не по-русски" % key)
    return errors


def k11():
    """Info.plist iPhone: «Здоровье», «Файлы», экран запуска, без фоновых режимов часов."""
    errors = []
    info = load_plist(TARGETS[PHONE]["info_plist"])
    if not has_cyrillic(info.get("NSHealthShareUsageDescription")):
        errors.append("NSHealthShareUsageDescription пустой или не по-русски")
    for key in ("UIFileSharingEnabled", "LSSupportsOpeningDocumentsInPlace", "LSRequiresIPhoneOS"):
        if info.get(key) is not True:
            errors.append("%s = %r, ожидалось true" % (key, info.get(key)))
    if not isinstance(info.get("UILaunchScreen"), dict):
        errors.append("UILaunchScreen = %r, нужен словарь" % (info.get("UILaunchScreen"),))
    if "WKBackgroundModes" in info:
        errors.append("есть WKBackgroundModes (ключ часов)")
    return errors


def k12():
    """В обоих Info.plist версии и идентификатор подставляются из настроек сборки."""
    errors = []
    for name in (PHONE, WATCH):
        rel_path = TARGETS[name]["info_plist"]
        try:
            info = load_plist(rel_path)
        except Problem as e:
            errors.append(str(e))
            continue
        for key, want in BUNDLE_KEYS.items():
            if info.get(key) != want:
                errors.append("%s: %s = %r, ожидалось %r" % (rel_path, key, info.get(key), want))
        if not has_cyrillic(info.get("CFBundleDisplayName")):
            errors.append("%s: CFBundleDisplayName пустое или не по-русски" % rel_path)
    return errors


def k13():
    """Права обеих целей: ровно HealthKit = true."""
    errors = []
    for name in (PHONE, WATCH):
        rel_path = TARGETS[name]["entitlements"]
        try:
            data = load_plist(rel_path)
        except Problem as e:
            errors.append(str(e))
            continue
        extra = sorted(set(data) - {HEALTHKIT_KEY})
        if extra:
            errors.append("%s: лишние ключи %s" % (rel_path, extra))
        # is True, а не == True: целое 1 в plist тоже равно True в Python.
        if data.get(HEALTHKIT_KEY) is not True:
            errors.append("%s: %s = %r, ожидалось true" % (rel_path, HEALTHKIT_KEY, data.get(HEALTHKIT_KEY)))
    return errors


def k14():
    """Одна точка входа @main на приложение, ни одной в общем коде, нет main.swift."""
    errors = []
    expected_main = {folder: 1 for folder in APP_DIRS}
    expected_main[SHARED_DIR] = 0
    for folder, want in expected_main.items():
        if not os.path.isdir(path(folder)):
            errors.append("нет папки %s" % folder)
            continue
        with_main = []
        for f in swift_files(folder):
            if os.path.basename(f) == "main.swift":
                errors.append("%s: файл main.swift (верхнеуровневый код)" % rel(f))
            with open(f, encoding="utf-8", errors="replace") as fh:
                if MAIN_ATTRIBUTE_RE.search(fh.read()):
                    with_main.append(rel(f))
        if len(with_main) != want:
            errors.append("%s: файлов с @main %d, ожидалось %d %s" % (folder, len(with_main), want, with_main))
    return errors


CHECKS = [
    ("К1", "project.yml читается, есть name, options, targets", k1),
    ("К2", "options: Xcode 16.4, xcode16_0, XcodeGen 2.48.0, язык ru, iOS 17.0 и watchOS 10.0", k2),
    ("К3", "две цели: TrainerPhone (iOS) и TrainerWatch (watchOS одной целью)", k3),
    ("К4", "часы встроены в приложение iPhone (Embed Watch Content)", k4),
    ("К5", "исходники: iOS+Shared и Watch+Shared, в Shared только .swift", k5),
    ("К6", "settings только base/configs/groups, bundle ID, Info.plist, права", k6),
    ("К7", "нет команды подписи в project.yml", k7),
    ("К8", "версии, режим Swift и GENERATE_INFOPLIST_FILE общие, цели их не переопределяют", k8),
    ("К9", "Signing.xcconfig, пример Local.xcconfig, строка в .gitignore", k9),
    ("К10", "Info.plist часов: WKApplication, компаньон, workout-processing, тексты", k10),
    ("К11", "Info.plist iPhone: «Здоровье», «Файлы», экран запуска", k11),
    ("К12", "CFBundle* из настроек сборки в обоих Info.plist", k12),
    ("К13", "права обеих целей: только HealthKit", k13),
    ("К14", "@main по одному в iOS/ и Watch/, нет в Shared/, нет main.swift", k14),
]
assert len(CHECKS) == TOTAL_CHECKS


def main():
    failed = 0
    for code, title, check in CHECKS:
        try:
            errors = check()
        except Problem as e:
            errors = [str(e)]
        except Exception as e:  # ошибка в самой проверке не должна прятать остальные
            errors = ["проверка не выполнилась: %s: %s" % (type(e).__name__, one_line(e))]
        if errors:
            failed += 1
            # Одинаковые сообщения (например, «project.yml не прочитан» для двух целей) один раз.
            for message in dict.fromkeys(errors):
                print("ОШИБКА %s: %s" % (code, message))
        else:
            print("ok  %s %s" % (code, title))
    print("Проверок: %d, с ошибками: %d" % (len(CHECKS), failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
