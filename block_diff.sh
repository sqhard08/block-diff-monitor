#!/usr/bin/env bash

set -euo pipefail

NODE_NAME="Example Node Testnet"

NODE_SERVICE_UNIT="example-node"

NETWORK_RPC_URLS=(
    "https://rpc1.example-network.com/status"
    "https://rpc2.example-network.com/status"
    "https://rpc3.example-network.com/status"
)

MAX_RPC_RETRIES=3
RPC_PORT="26657"

CONFIG_FILE="$HOME/.example-node/config/config.toml"

WAIT_TIME_MINUTES=5
DISK_SPACE_LIMIT=5
BLOCK_DIFF_THRESHOLD=100

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TELEGRAM_CONFIG="$SCRIPT_DIR/telegram.conf"

if [[ -f "$TELEGRAM_CONFIG" ]]; then
    source "$TELEGRAM_CONFIG"
else
    TELEGRAM_BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
    CHAT_ID="${CHAT_ID:-}"
fi

if [[ -z "$TELEGRAM_BOT_TOKEN" || -z "$CHAT_ID" ]]; then
    echo "Ошибка: TELEGRAM_BOT_TOKEN или CHAT_ID не установлены" >&2
    exit 1
fi

send_telegram_message() {
  local message="$1"
  local escaped_message
  escaped_message=$(printf '%s' "$message" | sed 's/&/%26/g; s/</%3C/g; s/>/%3E/g')

  if ! curl -s -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
    -d "chat_id=${CHAT_ID}" \
    -d "text=${escaped_message}" \
    --connect-timeout 10 --max-time 30 >/dev/null 2>&1; then
    echo "Предупреждение: Не удалось отправить сообщение в Telegram" >&2
  fi
}

check_upgrade_errors() {
    echo "Проверка логов на необходимость обновления ноды..." >&2

    local logs_output
    logs_output=$(journalctl -u "$NODE_SERVICE_UNIT" -n 50 --no-pager --no-hostname -o cat 2>/dev/null)

    if [[ $? -ne 0 ]]; then
        echo "Предупреждение: Не удалось получить логи службы $NODE_SERVICE_UNIT" >&2
        return 0
    fi

    if echo "$logs_output" | grep -q "UPGRADE"; then
        local upgrade_lines
        upgrade_lines=$(echo "$logs_output" | grep "UPGRADE")

        local message="🔄 $NODE_NAME - ТРЕБУЕТСЯ ОБНОВЛЕНИЕ НОДЫ!

Обнаружена ошибка обновления в логах:
$upgrade_lines

❗ Нода пытается обновиться, но встречает ошибки.
Необходимо проверить логи и выполнить обновление вручную.

Проверьте логи: journalctl -u $NODE_SERVICE_UNIT -f"

        send_telegram_message "$message"
        echo "Обнаружена необходимость обновления (найдено 'UPGRADE' в логах). Уведомление отправлено в Telegram."
        return 1
    fi

    return 0
}

cleanup() {
    local exit_code=$?
    exit $exit_code
}

trap cleanup EXIT INT TERM

get_network_height() {
    local attempt=1
    local max_attempts=$((${#NETWORK_RPC_URLS[@]} * MAX_RPC_RETRIES))

    for rpc_url in "${NETWORK_RPC_URLS[@]}"; do
        if [[ $attempt -gt 1 ]]; then
            echo "Переключение на следующий RPC сервер..." >&2
            sleep 1
        fi

        for retry in $(seq 1 $MAX_RPC_RETRIES); do
            echo "Попытка $attempt/$max_attempts: $rpc_url (попытка $retry)" >&2

            local network_status_output
            network_status_output=$(timeout 20 curl -s --max-time 15 --connect-timeout 3 --fail "$rpc_url" 2>&1)
            local curl_exit_code=$?

            if [[ $curl_exit_code -eq 0 ]]; then
                local network_height
                network_height=$(echo "$network_status_output" | jq -e -r '.result.sync_info.latest_block_height // empty' 2>&1)

                if [[ $? -eq 0 && -n "$network_height" && "$network_height" =~ ^[0-9]+$ ]]; then
                    echo "Успешно получена высота блока: $network_height из $rpc_url" >&2
                    echo "$network_height"
                    return 0
                else
                    echo "Ошибка парсинга JSON от $rpc_url: $network_height" >&2
                fi
            else
                echo "Ошибка подключения к $rpc_url (код: $curl_exit_code): $network_status_output" >&2
            fi

            ((attempt++))

            if [[ $retry -lt $MAX_RPC_RETRIES ]]; then
                local delay=$((retry * 2))
                echo "Ожидание $delay секунд перед следующей попыткой..." >&2
                sleep $delay
            fi
        done
    done

    local message="$NODE_NAME - Ошибка: Все RPC серверы недоступны после $max_attempts попыток"
    send_telegram_message "$message"
    echo "$message"
    return 1
}

check_dependencies() {
    for cmd in curl jq; do
        if ! command -v "$cmd" &> /dev/null; then
            echo "Ошибка: $cmd не установлен"
            exit 1
        fi
    done
}
check_dependencies

check_upgrade_errors
upgrade_error_detected=$?

if [[ $upgrade_error_detected -eq 1 ]]; then
    echo "Обнаружена критическая ошибка обновления. Скрипт завершён."
    exit 0
fi

if [[ ! -f "$CONFIG_FILE" ]]; then
    message="$NODE_NAME - Ошибка: Конфигурационный файл $CONFIG_FILE не существует"
    send_telegram_message "$message"
    echo "Ошибка: Конфигурационный файл $CONFIG_FILE не существует"
    exit 1
fi

rpc_port=$(grep -m 1 -E '^[[:space:]]*laddr[[:space:]]*=' "$CONFIG_FILE" | grep -v '^[[:space:]]*#' | sed -n 's/.*:\([0-9]\+\).*/\1/p')
if [[ -z "$rpc_port" ]]; then
    rpc_port="$RPC_PORT"
fi

local_status_output=$(timeout 15 curl -s --max-time 10 --connect-timeout 5 --fail "http://localhost:$rpc_port/status" 2>&1)
curl_exit_code=$?

if [[ $curl_exit_code -ne 0 ]]; then
    message="$NODE_NAME - Ошибка: Не удалось подключиться к локальному RPC http://localhost:$rpc_port/status. Код ошибки curl: $curl_exit_code. Ошибка: $local_status_output"
    send_telegram_message "$message"
    echo "$message"
    exit 1
fi

local_height_or_error=$(echo "$local_status_output" | jq -e -r '.result.sync_info.latest_block_height // empty' 2>&1)
if [[ $? -ne 0 ]]; then
    message="$NODE_NAME - Ошибка: Не удалось распарсить JSON от локального RPC. Ошибка jq: $local_height_or_error"
    send_telegram_message "$message"
    echo "$message"
    exit 1
fi
local_height="$local_height_or_error"

if [[ -z "$local_height" ]]; then
    message="$NODE_NAME - Ошибка: Не удалось получить высоту ЛОКАЛЬНОГО блока от localhost:$rpc_port/status. Ответ: $local_status_output"
    send_telegram_message "$message"
    echo "Ошибка: Не удалось получить высоту локального блока"
    exit 1
fi

network_height=$(get_network_height)
if [[ $? -ne 0 ]]; then
    exit 1
fi

if ! [[ "$local_height" =~ ^[0-9]+$ ]]; then
  message="$NODE_NAME - Ошибка: Неверные данные высоты локального блока. Локальная высота: $local_height"
  send_telegram_message "$message"
  echo "Ошибка: Неверные данные высоты локального блока. Завершение..."
  exit 1
fi

blocks_left=$((network_height - local_height))
if [ "$blocks_left" -lt 0 ]; then
  echo "$NODE_NAME - Предупреждение: Локальная высота ($local_height) больше сетевой высоты ($network_height)"
  exit 0
fi

if [ "$blocks_left" -gt $BLOCK_DIFF_THRESHOLD ]; then
  initial_blocks_diff=$blocks_left
  echo "Обнаружена разность блоков: $initial_blocks_diff. Ожидание $WAIT_TIME_MINUTES минут для повторной проверки..."

  sleep $((WAIT_TIME_MINUTES * 60))

  echo "Повторная проверка после ожидания..."

  local_status_output=$(timeout 15 curl -s --max-time 10 --connect-timeout 5 --fail "http://localhost:$rpc_port/status" 2>&1)
  curl_exit_code=$?

  if [[ $curl_exit_code -ne 0 ]]; then
    message="$NODE_NAME - Ошибка: Не удалось подключиться к локальному RPC при повторной проверке"
    send_telegram_message "$message"
    echo "$message"
    exit 1
  fi

  new_local_height=$(echo "$local_status_output" | jq -e -r '.result.sync_info.latest_block_height // empty' 2>&1)
  if [[ $? -ne 0 || -z "$new_local_height" ]]; then
    message="$NODE_NAME - Ошибка: Не удалось получить новую высоту локального блока при повторной проверке"
    send_telegram_message "$message"
    echo "$message"
    exit 1
  fi

  new_network_height=$(get_network_height)
  if [[ $? -ne 0 ]]; then
    exit 1
  fi

  new_blocks_diff=$((new_network_height - new_local_height))
  if [ "$new_blocks_diff" -lt 0 ]; then
    new_blocks_diff=0
  fi

  echo "Первоначальная разность: $initial_blocks_diff, новая разность: $new_blocks_diff"

  if [ "$new_blocks_diff" -gt "$initial_blocks_diff" ]; then
    echo "Разность блоков увеличилась ($initial_blocks_diff -> $new_blocks_diff). Требуется перезагрузка сервиса."

    available_space=$(df / --output=avail -BG | tail -n 1 | grep -o '[0-9]\+')
    if [ "$available_space" -lt $DISK_SPACE_LIMIT ]; then
      message="❌ $NODE_NAME - Недостаточно свободного места на диске: ${available_space}ГБ (требуется минимум ${DISK_SPACE_LIMIT}ГБ). Разность блоков увеличилась: $initial_blocks_diff -> $new_blocks_diff"
      send_telegram_message "$message"
      echo "$message"
      exit 1
    fi

  service_name="$NODE_SERVICE_UNIT"
    echo "Перезагрузка сервиса ${service_name}..."

    if sudo systemctl restart "${service_name}"; then
      message="🔄 $NODE_NAME - Сервис перезапущен из-за ухудшения синхронизации. Разность блоков: $initial_blocks_diff -> $new_blocks_diff"
      send_telegram_message "$message"
      echo "Сервис успешно перезапущен"
    else
      message="❌ $NODE_NAME - Ошибка перезапуска сервиса. Разность блоков: $initial_blocks_diff -> $new_blocks_diff"
      send_telegram_message "$message"
      echo "Ошибка при перезапуске сервиса"
      exit 1
    fi
  else
    if [ "$new_blocks_diff" -eq 0 ]; then
      message="✅ $NODE_NAME - Синхронизация восстановлена без перезагрузки! Разность блоков: $initial_blocks_diff -> $new_blocks_diff. Локальная высота: $new_local_height, Сетевая высота: $new_network_height"
    elif [ "$new_blocks_diff" -le "$BLOCK_DIFF_THRESHOLD" ]; then
      message="✅ $NODE_NAME - Синхронизация восстановлена без перезагрузки! Разность блоков: $initial_blocks_diff -> $new_blocks_diff (в пределах нормы ≤$BLOCK_DIFF_THRESHOLD). Локальная высота: $new_local_height, Сетевая высота: $new_network_height"
    else
      message="⚠️ $NODE_NAME - Разность блоков стабилизировалась: $initial_blocks_diff -> $new_blocks_diff. Нода ещё не синхронизирована. Локальная высота: $new_local_height, Сетевая высота: $new_network_height"
    fi
    send_telegram_message "$message"
    echo "$message"
  fi
else
  echo "Нода синхронизирована. Разница блоков: $blocks_left, что меньше или равно $BLOCK_DIFF_THRESHOLD."
fi
