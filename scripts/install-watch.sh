#!/bin/zsh
# Ждёт, пока часы ответят Mac, затем собирает TrainerWatch и ставит его на часы.
# Запуск: ./scripts/install-watch.sh [сколько минут ждать, по умолчанию 30]
# Для первой сборки нужен интернет: Apple вписывает часы в подпись.
set -u
cd "$(dirname "$0")/.."
LIMIT=$(( ${1:-30} * 60 ))
OUT=build/device-watch
LOG=build/watch-install.log
APP=$OUT/Build/Products/Debug-watchos/TrainerWatch.app
mkdir -p build
: > "$LOG"
say_() { print -r -- "$(date +%H:%M:%S)  $1" | tee -a "$LOG"; }

line=$(xcrun devicectl list devices 2>/dev/null | grep 'Watch[0-9]' | head -1)
# Имя в списке меняется, когда часы на связи, поэтому берём постоянный номер.
ID=$(print -r -- "$line" | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -1)
if [[ -z "$ID" ]]; then
  say_ "Часов нет в списке Mac. Сначала сопрягите их в Xcode: Cmd + Shift + 2."
  exit 1
fi

say_ "Жду часы. Разблокируйте их и не давайте экрану гаснуть."
while (( SECONDS < LIMIT )); do
  info=$(xcrun devicectl device info details --device "$ID" --timeout 25 2>&1)
  if ! print -r -- "$info" | grep -q 'tunnelState: connected'; then
    say_ "Часы пока не отвечают, пробую снова."
    sleep 3
    continue
  fi
  UDID=$(print -r -- "$info" | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' | head -1)
  say_ "Часы на связи. Собираю приложение."
  if ! xcodebuild -project Trainer.xcodeproj -scheme TrainerWatch -configuration Debug \
      -destination "id=$UDID" -destination-timeout 60 -derivedDataPath "$OUT" \
      -allowProvisioningUpdates -allowProvisioningDeviceRegistration build >> "$LOG" 2>&1; then
    say_ "Сборка не прошла: $(grep 'error:' "$LOG" | tail -1 | cut -c1-250)"
    curl -s -o /dev/null -m 6 https://developer.apple.com || say_ "На Mac нет интернета, а для подписи он нужен."
    sleep 5
    continue
  fi
  say_ "Сборка готова. Ставлю на часы, это может занять несколько минут."
  if xcrun devicectl device install app --device "$ID" "$APP" >> "$LOG" 2>&1; then
    say_ "ГОТОВО: приложение установлено на часы."
    exit 0
  fi
  say_ "Установка оборвалась, пробую снова."
done
say_ "Время вышло. Подробности: $LOG"
exit 1
