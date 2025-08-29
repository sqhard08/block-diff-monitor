# Block Diff Monitor

Block Diff Monitor is a comprehensive monitoring script designed to automatically track blockchain node synchronization status, detect desynchronization issues, and perform automatic recovery actions. The script monitors the difference between local and network block heights and provides real-time notifications via Telegram.

## Features

- **Automatic Node Monitoring**: Continuously monitors blockchain node synchronization status by comparing local and network block heights
- **Multi-RPC Support**: Uses multiple RPC endpoints with automatic failover for reliable network height retrieval  
- **Intelligent Recovery**: Automatically restarts node service when synchronization issues persist or worsen
- **Upgrade Detection**: Monitors node logs for upgrade requirements and sends immediate alerts
- **Telegram Notifications**: Sends detailed status updates and alerts via Telegram bot
- **Disk Space Monitoring**: Checks available disk space before performing service restarts
- **Robust Error Handling**: Comprehensive error handling with retry mechanisms and fallback options
- **Configurable Thresholds**: Customizable block difference thresholds and monitoring intervals

## Requirements

- **Linux OS**: Script designed for Linux systems with systemd
- **Bash**: Bash shell environment
- **curl**: For HTTP requests to RPC endpoints
- **jq**: For JSON parsing
- **systemctl**: For service management
- **journalctl**: For log monitoring
- **Telegram Bot**: Bot token and chat ID for notifications

## Installation

1. **Clone the Repository**:
   ```bash
   git clone https://github.com/sqhard08/block-diff-monitor.git
   cd block-diff-monitor
   ```

2. **Make Script Executable**:
   ```bash
   chmod +x block_diff.sh
   ```

3. **Install Dependencies**:
   ```bash
   # Ubuntu/Debian
   sudo apt update
   sudo apt install curl jq
   
   # CentOS/RHEL
   sudo yum install curl jq
   ```

## Configuration

### Required Configuration

Edit the script to configure your specific node settings:

```bash
# Node settings
NODE_NAME="Your Node Name"
NODE_SERVICE_UNIT="your-node-service"  # systemd service name

# RPC endpoints (add your network's RPC URLs)
NETWORK_RPC_URLS=(
    "https://rpc1.yournetwork.com/status"
    "https://rpc2.yournetwork.com/status"
)

# Configuration file path
CONFIG_FILE="$HOME/.your-node/config/config.toml"
```

### Telegram Configuration (Security Best Practices)

**⚠️ Important: Never commit sensitive tokens to version control!**

1. **Create configuration file**:
   ```bash
   cp telegram.conf.example telegram.conf
   ```

2. **Edit telegram.conf with your credentials**:
   ```bash
   nano telegram.conf
   ```
   
   Add your actual values:
   ```bash
   TELEGRAM_BOT_TOKEN="1234567890:ABCdefGHIjklMNOpqrsTUVwxyz"
   CHAT_ID="-1001234567890"
   ```

3. **Secure the file**:
   ```bash
   chmod 600 telegram.conf
   ```

**Alternative methods:**

- **Environment variables** (for production):
  ```bash
  export TELEGRAM_BOT_TOKEN="your_bot_token_here"
  export CHAT_ID="your_chat_id_here"
  ```

- **System-wide configuration** (more secure):
  ```bash
  sudo nano /etc/block-diff-monitor/telegram.conf
  sudo chown root:root /etc/block-diff-monitor/telegram.conf
  sudo chmod 600 /etc/block-diff-monitor/telegram.conf
  ```

### How to Get Telegram Credentials

1. **Create a Telegram Bot**:
   - Message @BotFather on Telegram
   - Use `/newbot` command
   - Follow instructions to get your `TELEGRAM_BOT_TOKEN`

2. **Get Chat ID**:
   - Add your bot to a chat or group
   - Send a message to the chat
   - Visit: `https://api.telegram.org/bot<YOUR_BOT_TOKEN>/getUpdates`
   - Find your `CHAT_ID` in the response

### Monitoring Parameters

Customize monitoring thresholds:

```bash
WAIT_TIME_MINUTES=5          # Wait time between checks (minutes)
DISK_SPACE_LIMIT=5           # Minimum free disk space in GB
BLOCK_DIFF_THRESHOLD=90      # Maximum block difference for sync
MAX_RPC_RETRIES=3           # Retries per RPC endpoint
```

## Usage

### Manual Execution

Run the script manually:
```bash
./block_diff.sh
```

### Automated Monitoring with Cron

Add to crontab for regular monitoring:

```bash
# Edit crontab
crontab -e

# Run every 10 minutes
*/10 * * * * /path/to/block_diff.sh >> /var/log/block_diff.log 2>&1

# Run every hour
0 * * * * /path/to/block_diff.sh >> /var/log/block_diff.log 2>&1
```

### Systemd Service (Recommended)

Create a systemd service for continuous monitoring:

1. **Create service file**:
   ```bash
   sudo nano /etc/systemd/system/block-diff-monitor.service
   ```

2. **Add service configuration**:
   ```ini
   [Unit]
   Description=Block Diff Monitor
   After=network.target

   [Service]
   Type=simple
   User=your_user
   WorkingDirectory=/path/to/block-diff-monitor
   ExecStart=/path/to/block-diff-monitor/block_diff.sh
   Restart=always
   RestartSec=600
   # For production, use environment variables or secure config files
   # Environment=TELEGRAM_BOT_TOKEN=your_token
   # Environment=CHAT_ID=your_chat_id

   [Install]
   WantedBy=multi-user.target
   ```

3. **Enable and start service**:
   ```bash
   sudo systemctl daemon-reload
   sudo systemctl enable block-diff-monitor
   sudo systemctl start block-diff-monitor
   ```

**Note**: For production deployments, store Telegram credentials in `/etc/block-diff-monitor/telegram.conf` instead of environment variables in the service file.

## How It Works

1. **Initial Checks**: Validates dependencies and configuration files
2. **Log Analysis**: Scans node logs for upgrade requirements or critical errors
3. **Height Comparison**: Retrieves local and network block heights via RPC
4. **Sync Assessment**: Calculates block difference and determines sync status
5. **Recovery Logic**: 
   - If difference exceeds threshold, waits and rechecks
   - If situation worsens, automatically restarts node service
   - If improvement detected, sends positive notification
6. **Notifications**: Sends detailed status updates via Telegram

## Notification Types

- ✅ **Sync Restored**: Node successfully synchronized
- ⚠️ **Monitoring Alert**: Block difference detected but stabilizing
- 🔄 **Service Restart**: Automatic service restart performed
- ❌ **Critical Error**: Service restart failed or insufficient disk space
- 🔄 **Upgrade Required**: Node upgrade needed based on log analysis
