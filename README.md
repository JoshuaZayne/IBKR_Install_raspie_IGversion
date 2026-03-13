# IBKR IB Gateway Installer for Raspberry Pi

Automatically detects your system's OS and CPU architecture, then downloads and installs the correct version of Interactive Brokers (IBKR) IB Gateway — with built-in error handling, retries, and step-by-step progress tracking.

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

## Installation Steps

The script runs 9 clearly labeled steps with full error handling at each stage:

| Step | Name | What It Does |
|------|------|-------------|
| 1 | **Preflight Checks** | Verifies `curl`, `sudo`, internet connectivity, and disk space |
| 2 | **System Detection** | Identifies OS, CPU architecture, and Raspberry Pi model |
| 3 | **Build Download URL** | Selects the correct installer URL and verifies it's reachable |
| 4 | **Install Java** | Installs OpenJDK if missing (supports apt, dnf, yum, pacman, brew) |
| 5 | **Download IB Gateway** | Downloads the installer with **3 automatic retries** on failure |
| 6 | **Verify Download** | Checks file size, detects HTML error pages, validates file format |
| 7 | **Run Installer** | Executes the IB Gateway installer |
| 8 | **Verify Installation** | Confirms install directory, launcher script, and JAR files exist |
| 9 | **Summary** | Displays version, launch command, API ports, and next steps |

## Error Handling

- **`try()` function** — Bash equivalent of try/catch with configurable retries and delays
- **Automatic retries** — Downloads retry 3 times with 10-second delays (handles WiFi dropouts on Pi)
- **Cleanup trap** — Temporary files are removed on exit, Ctrl+C, or failure
- **Validation at every step** — File size checks, HTML error page detection, shebang verification
- **Clear error messages** — Every failure tells you exactly what went wrong and how to fix it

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
- `curl` (auto-installed if missing)
- Internet connection
- `sudo` access (for Java installation only)
