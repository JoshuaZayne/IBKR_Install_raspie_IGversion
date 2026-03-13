# IBKR IB Gateway Installer for Raspberry Pi

Automatically detects your system's OS and CPU architecture, then downloads and installs the correct version of Interactive Brokers (IBKR) IB Gateway.

**Why IB Gateway instead of TWS?** IBKR Trader Workstation (TWS) does **not** provide a native Linux ARM64 build, so it cannot run on a Raspberry Pi. IB Gateway **does** have an ARM64 build and exposes the same trading API.

## Supported Platforms

| Platform | Architecture | Status |
|----------|-------------|--------|
| Linux (Raspberry Pi 3/4/5) | ARM64 (aarch64) | Fully supported |
| Linux (Desktop/Server) | x86_64 | Fully supported |
| macOS (Apple Silicon) | ARM64 | Supported |
| macOS (Intel) | x86_64 | Supported |

## Quick Start

```bash
git clone https://github.com/JoshuaZayne/IBKR_Install_raspie_IGversion.git
cd IBKR_Install_raspie_IGversion
chmod +x install_ibgateway.sh
./install_ibgateway.sh
```

## Usage

```bash
./install_ibgateway.sh              # Install stable version (default)
./install_ibgateway.sh --latest     # Install latest version
./install_ibgateway.sh --help       # Show help
```

## What the Script Does

1. **Detects** your OS (Linux/macOS) and CPU architecture (x86_64/ARM64)
2. **Identifies** Raspberry Pi devices specifically via `/proc/device-tree/model`
3. **Installs Java** (OpenJDK) if not already present
4. **Downloads** the correct IB Gateway build from IBKR's servers
5. **Runs** the installer
6. **Displays** post-install info (launch command, API ports, etc.)

## After Installation

```bash
# Launch IB Gateway
~/Jts/ibgateway/<version>/ibgateway
```

Default API ports:
- **4001** — Live trading
- **4002** — Paper trading

## Requirements

- 64-bit OS (32-bit ARM is not supported by IBKR)
- `curl`
- Internet connection
- `sudo` access (for Java installation only)
