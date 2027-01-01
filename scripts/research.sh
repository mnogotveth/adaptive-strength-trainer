#!/bin/bash
# Расчёты по записям тренировок.
#   ./scripts/research.sh ПАПКА [КУДА]   отчёт по записям, по умолчанию в build/research
#   ./scripts/research.sh --demo         отчёт по синтетическим данным в build/research-demo
# Записи только читаются.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    echo "Запуск: research.sh ПАПКА [КУДА] или research.sh --demo" >&2
    exit 2
fi
if [ "$1" = "--demo" ]; then
    out="${2:-$root/build/research-demo}"
else
    [ -d "$1" ] || { echo "Нет такой папки: $1" >&2; exit 2; }
    out="${2:-$root/build/research}"
fi
# Сборка из корня проекта, запуск из папки пользователя: относительные пути остаются его.
(cd "$root" && mkdir -p build &&
    swiftc -O -j8 -swift-version 6 -o build/research-tool $(find Shared Research -name '*.swift' | sort))
version="$(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo неизвестна)"
if [ -n "$(git -C "$root" status --porcelain 2>/dev/null)" ]; then
    version="$version, есть незакоммиченные правки"
fi
RESEARCH_VERSION="$version" "$root/build/research-tool" "$1" "$out"
