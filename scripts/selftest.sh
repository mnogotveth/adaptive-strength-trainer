#!/bin/bash
# Самотест общей логики без Xcode.
# Собирает Shared/, SelfTest/ и расчёты Research/Analysis/ компилятором swiftc и запускает получившуюся программу.
# Код выхода 0 — все проверки прошли.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
# -swift-version 6 включает строгую проверку Swift 6 (в том числе гонок данных),
# чтобы общий код без переделок подошёл и для часов, и для iPhone.
# Пути в проекте без пробелов, поэтому простой подстановки find достаточно.
# -O: прогон идёт около 3 с вместо 30 с, числа те же. Проверки precondition и
# переполнения в -O остаются, отключается только assert (в проекте его нет).
# -j8: файлы компилируются параллельно, сборка около 10 с вместо 35 с.
swiftc -O -j8 -swift-version 6 -o build/selftest $(find Shared SelfTest Research/Analysis -name '*.swift' | sort)
./build/selftest
