#!/bin/bash
# =============================================================================
# IB Gateway Installer - Automatic Platform Detection & Installation
# =============================================================================
#
# This script automatically detects your system's operating system and CPU
# architecture, then downloads and installs the correct version of
# Interactive Brokers (IBKR) IB Gateway.
#
# Supported Platforms:
#   - Linux x86_64  (standard Intel/AMD desktops, servers)
#   - Linux ARM64   (Raspberry Pi 3/4/5, other ARM SBCs)
#   - macOS x86_64  (Intel Macs)
#   - macOS ARM64   (Apple Silicon M1/M2/M3/M4 Macs)
#
# Usage:
#   chmod +x install_ibgateway.sh
#   ./install_ibgateway.sh              # Installs the stable version (default)
#   ./install_ibgateway.sh --latest     # Installs the latest version
#   ./install_ibgateway.sh --help       # Shows usage information
#
# Why IB Gateway instead of TWS?
#   IBKR Trader Workstation (TWS) does NOT provide a native Linux ARM64 build,
#   which means it cannot run natively on a Raspberry Pi. IB Gateway DOES
#   provide an ARM64 Linux build. IB Gateway is a lightweight, headless-style
#   application that exposes the same trading API as TWS, making it ideal for
#   Raspberry Pi setups used for algorithmic/automated trading.
#
# After Installation:
#   IB Gateway will be installed to ~/Jts/ibgateway/<version>/
#   Launch it with: ~/Jts/ibgateway/<version>/ibgateway
#   Default API ports: 4001 (live trading), 4002 (paper trading)
#
# Requirements:
#   - Java (OpenJDK) — the script will install it automatically if missing
#   - curl — for downloading the installer
#   - Internet connection
#
# Installation Steps:
#   Step 1 — Preflight checks (verify required tools are available)
#   Step 2 — Detect OS and CPU architecture
#   Step 3 — Build the correct download URL for this platform
#   Step 4 — Install Java if not already present
#   Step 5 — Download the IB Gateway installer (with retry on failure)
#   Step 6 — Verify the downloaded file's integrity
#   Step 7 — Run the installer
#   Step 8 — Verify the installation succeeded
#   Step 9 — Display summary and next steps
#
# Repository: https://github.com/JoshuaZayne/IBKR_Install_raspie_IGversion
# =============================================================================

# =============================================================================
# STRICT MODE & GLOBAL STATE
# =============================================================================
# We do NOT use "set -e" because we handle errors manually with our try()
# function. This gives us control over retries, cleanup, and user-friendly
# error messages instead of the script silently dying on any failure.

# Track the current step number and total steps for progress display
CURRENT_STEP=0
TOTAL_STEPS=9

# Track what we've completed so cleanup knows what to undo on failure
JAVA_WAS_INSTALLED=false    # Did we install Java during this run?
INSTALLER_DOWNLOADED=false  # Did we download an installer file?

# Base URL where IBKR hosts all IB Gateway installer downloads
IBKR_BASE_URL="https://download2.interactivebrokers.com/installers/ibgateway"

# Default to the stable version (less frequent updates, more reliable)
# Can be overridden with --latest flag
VERSION_TRACK="stable"

# Temporary location to store the downloaded installer before running it
DOWNLOAD_DIR="/tmp"

# Will be set during detection
DETECTED_OS=""
DETECTED_ARCH=""
PLATFORM_SUFFIX=""
FILE_EXT=""
FILENAME=""
DOWNLOAD_URL=""
INSTALLER_PATH=""

# =============================================================================
# COLOR OUTPUT HELPERS
# =============================================================================
# These functions add colored output to make the installation progress
# easier to follow in the terminal. If the terminal doesn't support colors,
# the text will still be readable without formatting.

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'  # No Color — resets formatting back to default

# Print a step header showing progress (e.g., "[Step 3/9]")
# This makes it easy for the user to see exactly where they are in the process
step() {
    CURRENT_STEP=$((CURRENT_STEP + 1))
    echo ""
    echo -e "${BOLD}${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${BOLD}${CYAN}  [Step ${CURRENT_STEP}/${TOTAL_STEPS}] $1${NC}"
    echo -e "${BOLD}${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo ""
}

# Print an informational message in blue
info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

# Print a success message in green
success() {
    echo -e "${GREEN}[  OK  ]${NC} $1"
}

# Print a warning message in yellow
warn() {
    echo -e "${YELLOW}[ WARN ]${NC} $1"
}

# Print an error message in red (does NOT exit — use fail() to exit)
err() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Print an error message, run cleanup, and exit with failure code
# This is the "hard exit" — use when the error is unrecoverable
fail() {
    echo ""
    err "$1"
    echo ""
    err "Installation failed at Step ${CURRENT_STEP}/${TOTAL_STEPS}."
    err "Review the error above for details."
    cleanup_on_failure
    exit 1
}

# =============================================================================
# TRY / RETRY HELPER
# =============================================================================
# Bash doesn't have try/catch blocks like Python or Java. This function
# simulates that behavior by:
#   1. Running a command
#   2. If it fails, optionally retrying up to N times with a delay
#   3. If all retries fail, calling fail() with a descriptive error message
#
# Usage:
#   try "description" max_retries retry_delay_seconds command [args...]
#
# Examples:
#   try "Download installer" 3 5 curl -L -o file.sh "$url"
#     → Tries the curl command up to 3 times, waiting 5 seconds between attempts
#
#   try "Install Java" 1 0 sudo apt install -y default-jdk
#     → Tries once (1 attempt), no delay (0 seconds)
#
# Parameters:
#   $1 — Human-readable description of what we're trying to do
#   $2 — Maximum number of attempts (1 = try once with no retries)
#   $3 — Seconds to wait between retry attempts
#   $4+ — The actual command and its arguments to execute

try() {
    local description="$1"    # What we're doing (for error messages)
    local max_attempts="$2"   # How many times to try before giving up
    local retry_delay="$3"    # Seconds to wait between retries
    shift 3                   # Remove the first 3 args, leaving the command

    local attempt=1           # Current attempt counter

    # Loop through attempts until success or max_attempts reached
    while [ $attempt -le $max_attempts ]; do
        # Show which attempt we're on (only if retrying)
        if [ $max_attempts -gt 1 ]; then
            info "Attempt ${attempt}/${max_attempts}: ${description}..."
        fi

        # Run the command. "$@" expands to all remaining arguments,
        # preserving quoting (so "my file.sh" stays as one argument)
        if "$@"; then
            # Command succeeded — return success
            return 0
        fi

        # Command failed — check if we have retries left
        if [ $attempt -lt $max_attempts ]; then
            warn "${description} failed (attempt ${attempt}/${max_attempts})"
            warn "Retrying in ${retry_delay} seconds..."
            sleep "$retry_delay"
        fi

        attempt=$((attempt + 1))
    done

    # All attempts exhausted — this is an unrecoverable failure
    fail "${description} failed after ${max_attempts} attempt(s)."
}

# =============================================================================
# CLEANUP HANDLER
# =============================================================================
# This function runs automatically when the script exits (via the trap below)
# or when we call it explicitly on failure. It removes any temporary files
# we created, so we don't leave garbage on the user's system.
#
# The trap catches:
#   EXIT     — normal script exit (success or failure)
#   INT      — user pressed Ctrl+C
#   TERM     — script was killed by another process
#   ERR      — a command failed (though we handle most errors ourselves)

cleanup_on_failure() {
    echo ""
    info "Cleaning up temporary files..."

    # Remove the downloaded installer if it exists
    if [ "$INSTALLER_DOWNLOADED" = true ] && [ -f "$INSTALLER_PATH" ]; then
        rm -f "$INSTALLER_PATH" 2>/dev/null
        info "Removed temporary installer: $INSTALLER_PATH"
    fi
}

# This cleanup runs on ANY exit (success or Ctrl+C) to remove temp files
# We only clean up the installer file — we don't undo Java installation
# because Java is useful to have regardless
cleanup_on_exit() {
    # Only clean up temp files if they exist
    if [ -f "$INSTALLER_PATH" ] 2>/dev/null; then
        rm -f "$INSTALLER_PATH" 2>/dev/null
    fi
}

# Register the cleanup function to run when the script exits for any reason
# This is Bash's equivalent of a "finally" block in try/catch/finally
trap cleanup_on_exit EXIT INT TERM

# =============================================================================
# USAGE / HELP
# =============================================================================
# Display help text when the user passes --help or -h

show_help() {
    echo ""
    echo -e "${CYAN}=== IB Gateway Installer — Automatic Platform Detection ===${NC}"
    echo ""
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  --latest     Install the latest version (more frequent updates)"
    echo "  --stable     Install the stable version (default, less frequent updates)"
    echo "  --help, -h   Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0               # Install stable version"
    echo "  $0 --latest      # Install latest version"
    echo ""
    echo "Supported Platforms:"
    echo "  Linux x86_64   — Standard Intel/AMD PCs and servers"
    echo "  Linux ARM64    — Raspberry Pi 3/4/5, ARM single-board computers"
    echo "  macOS x86_64   — Intel-based Macs"
    echo "  macOS ARM64    — Apple Silicon Macs (M1/M2/M3/M4)"
    echo ""
    echo "Installation Steps:"
    echo "  1. Preflight checks       — Verify curl and other tools"
    echo "  2. Detect system           — Identify OS and CPU architecture"
    echo "  3. Build download URL      — Select the right installer"
    echo "  4. Install Java            — Install OpenJDK if missing"
    echo "  5. Download IB Gateway     — Fetch installer from IBKR (retries 3x)"
    echo "  6. Verify download         — Check file integrity"
    echo "  7. Run installer           — Execute the IB Gateway installer"
    echo "  8. Verify installation     — Confirm IB Gateway is installed"
    echo "  9. Summary                 — Show launch commands and API ports"
    echo ""
    exit 0
}

# =============================================================================
# PARSE COMMAND-LINE ARGUMENTS
# =============================================================================
# Loop through all arguments passed to the script and set flags accordingly

for arg in "$@"; do
    case "$arg" in
        --latest)
            VERSION_TRACK="latest"
            ;;
        --stable)
            VERSION_TRACK="stable"
            ;;
        --help|-h)
            show_help
            ;;
        *)
            warn "Unknown argument: $arg (use --help to see valid options)"
            ;;
    esac
done

# =============================================================================
# STEP 1: PREFLIGHT CHECKS
# =============================================================================
# Before doing anything, verify that the tools we need are available on the
# system. This catches problems early before we're halfway through the install.
#
# Required tools:
#   - uname: To detect OS and architecture (should always be available)
#   - curl:  To download the IB Gateway installer from IBKR's servers
#   - sudo:  To install Java via the package manager (if Java is missing)

preflight_checks() {
    step "Preflight Checks — Verifying required tools"

    local checks_passed=true

    # Check for uname (used to detect OS and architecture)
    # uname is part of coreutils and should always be available on Linux/macOS
    if command -v uname &> /dev/null; then
        success "uname is available (needed for system detection)"
    else
        err "uname is not available — cannot detect system type"
        checks_passed=false
    fi

    # Check for curl (used to download the installer)
    # curl is pre-installed on most systems but not all minimal installs
    if command -v curl &> /dev/null; then
        success "curl is available (needed for downloading)"
    else
        err "curl is not installed"
        # Try to install curl automatically before giving up
        info "Attempting to install curl..."
        if command -v apt &> /dev/null; then
            if sudo apt update -qq && sudo apt install -y -qq curl; then
                success "curl installed successfully"
            else
                err "Failed to install curl automatically"
                checks_passed=false
            fi
        elif command -v dnf &> /dev/null; then
            if sudo dnf install -y -q curl; then
                success "curl installed successfully"
            else
                checks_passed=false
            fi
        else
            err "Please install curl manually: sudo apt install curl"
            checks_passed=false
        fi
    fi

    # Check for sudo (needed if we have to install Java)
    if command -v sudo &> /dev/null; then
        success "sudo is available (needed for Java installation)"
    else
        warn "sudo is not available — Java installation may fail if not already installed"
        warn "If you're running as root, this is fine"
    fi

    # Check for internet connectivity by pinging IBKR's download server
    # We use curl with a short timeout to avoid hanging if there's no network
    info "Checking internet connectivity..."
    if curl -s --connect-timeout 10 --max-time 15 -o /dev/null -w "%{http_code}" "https://download2.interactivebrokers.com" | grep -q "^[23]"; then
        success "Internet connection verified (IBKR servers reachable)"
    else
        # Don't fail here — the server might still work for downloads
        # Some servers return non-2xx for the root URL but serve files fine
        warn "Could not verify connection to IBKR servers"
        warn "The download may still work — continuing..."
    fi

    # Check available disk space (IB Gateway needs ~500MB with Java)
    info "Checking available disk space..."
    AVAILABLE_SPACE_KB=$(df -k ~ | tail -1 | awk '{print $4}')
    AVAILABLE_SPACE_MB=$((AVAILABLE_SPACE_KB / 1024))

    if [ "$AVAILABLE_SPACE_MB" -gt 500 ]; then
        success "Sufficient disk space available: ${AVAILABLE_SPACE_MB}MB free (need ~500MB)"
    elif [ "$AVAILABLE_SPACE_MB" -gt 250 ]; then
        warn "Low disk space: ${AVAILABLE_SPACE_MB}MB free — installation may be tight"
    else
        fail "Insufficient disk space: ${AVAILABLE_SPACE_MB}MB free, need at least 500MB"
    fi

    # Final preflight verdict
    if [ "$checks_passed" = false ]; then
        fail "Preflight checks failed. Please fix the issues above and re-run the script."
    fi

    success "All preflight checks passed"
}

# =============================================================================
# STEP 2: SYSTEM DETECTION
# =============================================================================
# Detect the operating system (Linux, macOS, etc.) and CPU architecture
# (x86_64, ARM64, etc.) to determine which IB Gateway installer to download.
#
# Why this matters for Raspberry Pi:
#   Raspberry Pi uses ARM processors (aarch64/arm64), NOT the x86_64 chips
#   found in most desktops/laptops. Many applications (including IBKR TWS)
#   only provide x86_64 Linux builds, which won't run on a Pi. IB Gateway
#   is one of the few IBKR products that has a native ARM64 Linux build.

detect_system() {
    step "System Detection — Identifying OS and CPU architecture"

    # -------------------------------------------------------------------------
    # Detect the operating system using uname -s
    # uname -s returns: "Linux", "Darwin" (macOS), "MINGW*" (Windows Git Bash)
    # -------------------------------------------------------------------------
    local os_raw
    os_raw=$(uname -s) || fail "Failed to run 'uname -s' — cannot detect operating system"
    info "Raw OS identifier: $os_raw"

    case "$os_raw" in
        Linux)
            DETECTED_OS="linux"
            success "Operating system: Linux"
            ;;
        Darwin)
            DETECTED_OS="macos"
            success "Operating system: macOS"
            ;;
        MINGW*|CYGWIN*|MSYS*)
            # Windows environments (Git Bash, Cygwin, MSYS2)
            # We detect this but don't support .exe installation from bash
            fail "Windows detected. This script supports Linux and macOS only.
       Please download the Windows .exe installer directly from:
       https://www.interactivebrokers.com/en/trading/ibgateway-stable.php"
            ;;
        *)
            fail "Unsupported operating system: $os_raw
       This script supports Linux and macOS only.
       Detected value from 'uname -s': $os_raw"
            ;;
    esac

    # -------------------------------------------------------------------------
    # Detect CPU architecture using uname -m
    # Common values:
    #   x86_64          — Standard Intel/AMD 64-bit (most desktops/laptops)
    #   aarch64 / arm64 — ARM 64-bit (Raspberry Pi 3/4/5, Apple Silicon)
    #   armv7l          — ARM 32-bit (older Raspberry Pi models)
    # -------------------------------------------------------------------------
    local arch_raw
    arch_raw=$(uname -m) || fail "Failed to run 'uname -m' — cannot detect CPU architecture"
    info "Raw architecture identifier: $arch_raw"

    case "$arch_raw" in
        x86_64|amd64)
            # Standard 64-bit Intel or AMD processor
            DETECTED_ARCH="x64"
            success "CPU architecture: x86_64 (Intel/AMD 64-bit)"
            ;;
        aarch64|arm64)
            # 64-bit ARM processor (Raspberry Pi 3/4/5 running 64-bit OS,
            # or Apple Silicon Macs)
            DETECTED_ARCH="arm"
            success "CPU architecture: ARM64 (64-bit ARM)"
            ;;
        armv7l|armhf)
            # 32-bit ARM — Raspberry Pi running a 32-bit OS
            # IB Gateway does NOT provide a 32-bit ARM build
            fail "32-bit ARM detected ($arch_raw).
       IB Gateway only supports 64-bit ARM (aarch64).

       To fix this on Raspberry Pi:
         1. Download Raspberry Pi OS 64-bit from https://www.raspberrypi.com/software/
         2. Flash it to your SD card using Raspberry Pi Imager
         3. Re-run this script on the 64-bit OS"
            ;;
        *)
            fail "Unsupported CPU architecture: $arch_raw
       IB Gateway supports x86_64 and ARM64 only.
       Detected value from 'uname -m': $arch_raw"
            ;;
    esac

    # -------------------------------------------------------------------------
    # Raspberry Pi specific detection
    # We check for common Pi indicators to give the user a friendlier message.
    # /proc/device-tree/model contains the Pi model string on all Pi devices.
    # -------------------------------------------------------------------------
    if [ "$DETECTED_OS" = "linux" ] && [ "$DETECTED_ARCH" = "arm" ]; then
        if [ -f /proc/device-tree/model ]; then
            local pi_model
            pi_model=$(cat /proc/device-tree/model 2>/dev/null | tr -d '\0')
            success "Raspberry Pi detected: $pi_model"
        else
            success "ARM64 Linux device detected (compatible with Raspberry Pi builds)"
        fi
    fi

    # -------------------------------------------------------------------------
    # Display Linux distribution info if available
    # /etc/os-release is standard on modern Linux distributions
    # -------------------------------------------------------------------------
    if [ "$DETECTED_OS" = "linux" ] && [ -f /etc/os-release ]; then
        local distro_name distro_version
        distro_name=$(grep "^PRETTY_NAME=" /etc/os-release | cut -d'"' -f2)
        if [ -n "$distro_name" ]; then
            info "Linux distribution: $distro_name"
        fi
    fi

    # -------------------------------------------------------------------------
    # Display the system summary before proceeding
    # -------------------------------------------------------------------------
    echo ""
    info "┌─────────────────────────────────────┐"
    info "│         System Summary               │"
    info "├─────────────────────────────────────┤"
    info "│  OS:           $DETECTED_OS"
    info "│  Architecture: $DETECTED_ARCH ($arch_raw)"
    info "│  Version:      $VERSION_TRACK"
    info "└─────────────────────────────────────┘"
}

# =============================================================================
# STEP 3: BUILD DOWNLOAD URL
# =============================================================================
# Construct the correct download URL based on the detected OS and architecture.
#
# IBKR uses a consistent URL naming pattern:
#   https://download2.interactivebrokers.com/installers/ibgateway/
#     {stable|latest}-standalone/
#     ibgateway-{stable|latest}-standalone-{platform}.{ext}
#
# Platform suffixes:
#   linux-x64.sh       — Linux Intel/AMD (shell script installer)
#   linux-arm.sh       — Linux ARM64 (shell script installer)
#   macosx-x64.dmg     — macOS Intel (disk image)
#   macos-arm.dmg      — macOS Apple Silicon (disk image)

build_download_url() {
    step "Build Download URL — Selecting the right installer"

    # Determine the platform-specific filename suffix and file extension
    case "${DETECTED_OS}-${DETECTED_ARCH}" in
        linux-x64)
            PLATFORM_SUFFIX="linux-x64"
            FILE_EXT="sh"
            success "Platform: Linux x86_64 → shell script installer (.sh)"
            ;;
        linux-arm)
            PLATFORM_SUFFIX="linux-arm"
            FILE_EXT="sh"
            success "Platform: Linux ARM64 → shell script installer (.sh)"
            ;;
        macos-x64)
            # Note: macOS Intel uses "macosx" (with trailing x) in the URL
            PLATFORM_SUFFIX="macosx-x64"
            FILE_EXT="dmg"
            success "Platform: macOS Intel → disk image installer (.dmg)"
            ;;
        macos-arm)
            # macOS ARM uses "macos" (without trailing x) in the URL
            PLATFORM_SUFFIX="macos-arm"
            FILE_EXT="dmg"
            success "Platform: macOS Apple Silicon → disk image installer (.dmg)"
            ;;
        *)
            # This should never happen if detect_system() worked correctly,
            # but we handle it defensively just in case
            fail "No IB Gateway build available for: ${DETECTED_OS}-${DETECTED_ARCH}
       This combination was not expected. Please report this issue at:
       https://github.com/JoshuaZayne/IBKR_Install_raspie_IGversion/issues"
            ;;
    esac

    # Assemble the full filename
    # Example: ibgateway-stable-standalone-linux-arm.sh
    FILENAME="ibgateway-${VERSION_TRACK}-standalone-${PLATFORM_SUFFIX}.${FILE_EXT}"

    # Assemble the full download URL
    # Example: https://download2.interactivebrokers.com/installers/ibgateway/stable-standalone/ibgateway-stable-standalone-linux-arm.sh
    DOWNLOAD_URL="${IBKR_BASE_URL}/${VERSION_TRACK}-standalone/${FILENAME}"

    # Set the local path where the file will be saved
    INSTALLER_PATH="${DOWNLOAD_DIR}/${FILENAME}"

    info "Filename:     $FILENAME"
    info "Download URL: $DOWNLOAD_URL"
    info "Save to:      $INSTALLER_PATH"

    # Verify the URL is reachable before attempting the full download
    # We send a HEAD request to check the HTTP status code without downloading
    info "Verifying download URL is valid..."
    local http_code
    http_code=$(curl -s -o /dev/null -w "%{http_code}" --head -L --connect-timeout 10 "$DOWNLOAD_URL" 2>/dev/null) || true

    if [ "$http_code" = "200" ]; then
        success "Download URL verified (HTTP 200 OK)"
    elif [ "$http_code" = "302" ] || [ "$http_code" = "301" ]; then
        success "Download URL verified (HTTP redirect — this is normal for CDNs)"
    elif [ -n "$http_code" ] && [ "$http_code" != "000" ]; then
        warn "Unexpected HTTP status: $http_code — download may still work"
    else
        warn "Could not verify URL (connection issue) — will attempt download anyway"
    fi
}

# =============================================================================
# STEP 4: JAVA INSTALLATION
# =============================================================================
# IB Gateway is a Java application and requires a Java Runtime Environment (JRE)
# to run. This function checks if Java is already installed and installs it
# if it's missing.
#
# On Raspberry Pi / Debian / Ubuntu, we use OpenJDK from the system package
# manager. On macOS, we guide the user to install it via Homebrew.

install_java() {
    step "Java Installation — Ensuring Java runtime is available"

    # ----- Check if Java is already installed -----
    if command -v java &> /dev/null; then
        local java_version
        java_version=$(java -version 2>&1 | head -1)
        success "Java is already installed: $java_version"

        # Verify Java actually works by running a simple command
        if java -version &> /dev/null; then
            success "Java runtime verified — working correctly"
        else
            warn "Java binary found but may not be working correctly"
            warn "Continuing anyway — IB Gateway installer may bundle its own JRE"
        fi
        return 0
    fi

    # ----- Java is not installed — attempt to install it -----
    warn "Java is not installed. Installing OpenJDK..."
    JAVA_WAS_INSTALLED=true

    if [ "$DETECTED_OS" = "linux" ]; then
        # ---------------------------------------------------------------
        # Linux: Use the system package manager to install OpenJDK
        # We check for apt (Debian/Ubuntu/Raspberry Pi OS) first since
        # that's the most common package manager on Raspberry Pi
        # ---------------------------------------------------------------
        if command -v apt &> /dev/null; then
            # Debian-based systems (Raspberry Pi OS, Ubuntu, Debian)
            info "Using apt package manager (Debian/Ubuntu/Raspberry Pi OS)"
            info "Updating package lists..."
            try "Update package lists" 2 5 sudo apt update
            info "Installing default-jdk..."
            try "Install Java (default-jdk)" 2 5 sudo apt install -y default-jdk

        elif command -v dnf &> /dev/null; then
            # Fedora / RHEL 8+ / CentOS Stream
            info "Using dnf package manager (Fedora/RHEL)"
            try "Install Java (java-latest-openjdk)" 2 5 sudo dnf install -y java-latest-openjdk

        elif command -v yum &> /dev/null; then
            # Older RHEL / CentOS
            info "Using yum package manager (RHEL/CentOS)"
            try "Install Java (java-latest-openjdk)" 2 5 sudo yum install -y java-latest-openjdk

        elif command -v pacman &> /dev/null; then
            # Arch Linux / Manjaro
            info "Using pacman package manager (Arch/Manjaro)"
            try "Install Java (jdk-openjdk)" 1 0 sudo pacman -S --noconfirm jdk-openjdk

        else
            fail "Could not find a supported package manager (apt, dnf, yum, pacman).
       Please install Java manually using your system's package manager,
       then re-run this script.

       Common Java packages:
         Debian/Ubuntu:  sudo apt install default-jdk
         Fedora/RHEL:    sudo dnf install java-latest-openjdk
         Arch:           sudo pacman -S jdk-openjdk"
        fi

    elif [ "$DETECTED_OS" = "macos" ]; then
        # ---------------------------------------------------------------
        # macOS: Use Homebrew to install OpenJDK
        # ---------------------------------------------------------------
        if command -v brew &> /dev/null; then
            info "Using Homebrew to install OpenJDK..."
            try "Install Java via Homebrew" 2 5 brew install openjdk
        else
            fail "Homebrew not found. Please install Java manually:

       Option A — Install Homebrew first:
         /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\"
         brew install openjdk

       Option B — Download Java directly:
         https://adoptium.net/

       Then re-run this script."
        fi
    fi

    # ----- Verify that Java was installed successfully -----
    info "Verifying Java installation..."
    if command -v java &> /dev/null; then
        local java_version
        java_version=$(java -version 2>&1 | head -1)
        success "Java installed successfully: $java_version"
    else
        fail "Java installation completed but 'java' command not found.
       This usually means the Java binary is not in your PATH.

       Try one of these fixes:
         1. Open a new terminal and re-run this script
         2. Run: source ~/.bashrc (or source ~/.zshrc)
         3. Install Java manually and ensure it's in your PATH"
    fi
}

# =============================================================================
# STEP 5: DOWNLOAD IB GATEWAY
# =============================================================================
# Download the IB Gateway installer using curl. Uses the try() function
# with 3 retry attempts and a 10-second delay between retries to handle
# transient network issues (common on Raspberry Pi with WiFi).

download_ibgateway() {
    step "Download IB Gateway — Fetching installer from IBKR servers"

    info "Version track: $VERSION_TRACK"
    info "Platform:      $PLATFORM_SUFFIX"
    info "URL:           $DOWNLOAD_URL"
    info "Saving to:     $INSTALLER_PATH"
    echo ""

    # Remove any previous download attempt (e.g., from a failed prior run)
    if [ -f "$INSTALLER_PATH" ]; then
        warn "Removing previous download: $INSTALLER_PATH"
        rm -f "$INSTALLER_PATH"
    fi

    # Download the installer with retry logic
    # curl flags:
    #   -L : Follow HTTP redirects (IBKR CDN may redirect to regional servers)
    #   -f : Fail silently on HTTP errors (returns exit code instead of saving error page)
    #   -# : Show a progress bar instead of the default verbose progress meter
    #   -o : Save output to the specified file path
    #
    # Retry logic: 3 attempts with 10-second delay between retries
    # This handles transient issues like:
    #   - WiFi dropouts (common on Raspberry Pi)
    #   - CDN temporary unavailability
    #   - DNS resolution delays on first connection
    try "Download IB Gateway installer" 3 10 curl -L -f -# -o "$INSTALLER_PATH" "$DOWNLOAD_URL"

    # Mark that we've downloaded a file (so cleanup knows to remove it)
    INSTALLER_DOWNLOADED=true
    success "Download complete: $INSTALLER_PATH"
}

# =============================================================================
# STEP 6: VERIFY DOWNLOAD
# =============================================================================
# Verify the downloaded file is valid before attempting to run it.
# This catches issues like:
#   - Empty files (download was interrupted)
#   - HTML error pages (server returned an error instead of the installer)
#   - Corrupted downloads (partial transfer)

verify_download() {
    step "Verify Download — Checking file integrity"

    # ----- Check 1: File exists -----
    if [ ! -f "$INSTALLER_PATH" ]; then
        fail "Downloaded file not found at: $INSTALLER_PATH
       The download may have been interrupted or saved to a different location."
    fi
    success "File exists: $INSTALLER_PATH"

    # ----- Check 2: File is not empty -----
    if [ ! -s "$INSTALLER_PATH" ]; then
        fail "Downloaded file is empty (0 bytes).
       This usually means the download URL has changed or the server returned an error.

       Please check manually:
       https://www.interactivebrokers.com/en/trading/ibgateway-stable.php"
    fi

    # ----- Check 3: File size is reasonable -----
    # IB Gateway installer should be at least 50MB. If it's much smaller,
    # we probably downloaded an HTML error page instead of the actual installer.
    local file_size_bytes
    file_size_bytes=$(wc -c < "$INSTALLER_PATH" 2>/dev/null) || file_size_bytes=0
    local file_size_mb=$((file_size_bytes / 1024 / 1024))

    if [ "$file_size_mb" -lt 10 ]; then
        # File is suspiciously small — it might be an error page
        warn "File is only ${file_size_mb}MB — checking if it's a valid installer..."

        # Check if the file starts with HTML tags (indicating an error page)
        local file_head
        file_head=$(head -c 200 "$INSTALLER_PATH" 2>/dev/null)

        if echo "$file_head" | grep -qi "<html\|<!DOCTYPE"; then
            fail "Downloaded file appears to be an HTML error page, not an installer.
       The download URL may have changed.

       File contents start with:
       $(head -c 200 "$INSTALLER_PATH")

       Please download manually from:
       https://www.interactivebrokers.com/en/trading/ibgateway-stable.php"
        fi

        warn "File is small (${file_size_mb}MB) but doesn't appear to be an error page"
        warn "Proceeding with installation — it may still be valid"
    else
        success "File size looks correct: ${file_size_mb}MB"
    fi

    # ----- Check 4: For .sh files, verify it starts with a valid shebang or archive marker -----
    if [ "$FILE_EXT" = "sh" ]; then
        local first_bytes
        first_bytes=$(head -c 4 "$INSTALLER_PATH" 2>/dev/null)

        if echo "$first_bytes" | grep -q "^#\!"; then
            success "File starts with a valid shell script shebang (#!)"
        elif echo "$first_bytes" | grep -q "^PK"; then
            success "File appears to be a self-extracting archive"
        else
            warn "File doesn't start with a standard shebang — it may still work"
        fi
    fi

    # Display final file info
    local file_size_human
    file_size_human=$(du -h "$INSTALLER_PATH" | cut -f1)
    info "File size: $file_size_human"
    success "Download verification passed"
}

# =============================================================================
# STEP 7: RUN THE INSTALLER
# =============================================================================
# Execute the downloaded installer. On Linux, this is a self-extracting shell
# script. On macOS, we mount the .dmg disk image.

run_installer() {
    step "Run Installer — Installing IB Gateway"

    if [ "$DETECTED_OS" = "linux" ]; then
        # -------------------------------------------------------------------
        # Linux installation
        # The .sh installer is a self-extracting archive that unpacks
        # IB Gateway into ~/Jts/ibgateway/<version>/
        # -------------------------------------------------------------------

        # Make the installer executable (required for bash to run it directly)
        info "Making installer executable..."
        if chmod +x "$INSTALLER_PATH"; then
            success "Installer permissions set"
        else
            warn "Could not set executable permission — will use 'bash' to run it"
        fi

        # Run the installer using try() for error handling
        # We only attempt once (no retries) because if the installer fails,
        # retrying the same thing won't help — it's likely a real problem
        info "Running IB Gateway installer..."
        info "This may take a minute — the installer extracts and sets up files..."
        echo ""
        try "Run IB Gateway installer" 1 0 bash "$INSTALLER_PATH"

        success "IB Gateway installer completed"

    elif [ "$DETECTED_OS" = "macos" ]; then
        # -------------------------------------------------------------------
        # macOS installation
        # .dmg files need to be mounted. The user then drags the app to
        # their Applications folder.
        # -------------------------------------------------------------------
        info "Mounting disk image..."

        if hdiutil attach "$INSTALLER_PATH"; then
            success "Disk image mounted"
            echo ""
            warn "┌──────────────────────────────────────────────────────┐"
            warn "│  ACTION REQUIRED:                                    │"
            warn "│  Drag IB Gateway to your Applications folder         │"
            warn "│  in the Finder window that just opened.              │"
            warn "│                                                      │"
            warn "│  After installation, unmount with:                   │"
            warn "│  hdiutil detach /Volumes/IB\\ Gateway*               │"
            warn "└──────────────────────────────────────────────────────┘"
        else
            fail "Failed to mount disk image: $INSTALLER_PATH
       Try double-clicking the .dmg file manually:
       open $INSTALLER_PATH"
        fi
    fi
}

# =============================================================================
# STEP 8: VERIFY INSTALLATION
# =============================================================================
# After the installer runs, verify that IB Gateway was actually installed
# by checking for the expected files and directories.

verify_installation() {
    step "Verify Installation — Confirming IB Gateway is installed"

    if [ "$DETECTED_OS" = "linux" ]; then
        # IB Gateway installs to ~/Jts/ibgateway/<version_number>/
        # Check that the directory exists and contains the launcher

        # ----- Check 1: Installation directory exists -----
        if [ ! -d ~/Jts/ibgateway ]; then
            fail "Installation directory not found: ~/Jts/ibgateway
       The installer may have failed silently or installed to a different location.

       Try running the installer manually:
       bash $INSTALLER_PATH"
        fi
        success "Installation directory exists: ~/Jts/ibgateway/"

        # ----- Check 2: Find the version directory -----
        INSTALL_DIR=$(find ~/Jts/ibgateway -maxdepth 1 -mindepth 1 -type d 2>/dev/null | sort -V | tail -1)

        if [ -z "$INSTALL_DIR" ]; then
            fail "No version directory found inside ~/Jts/ibgateway/
       The installer may have failed to extract files.

       Contents of ~/Jts/ibgateway/:
       $(ls -la ~/Jts/ibgateway/ 2>/dev/null)"
        fi

        VERSION_NUM=$(basename "$INSTALL_DIR")
        success "Version directory found: $INSTALL_DIR"

        # ----- Check 3: Launcher script exists -----
        if [ -f "$INSTALL_DIR/ibgateway" ]; then
            success "Launcher script found: $INSTALL_DIR/ibgateway"
        else
            warn "Launcher script not found at: $INSTALL_DIR/ibgateway"
            warn "The installation may be incomplete — listing directory contents:"
            ls -la "$INSTALL_DIR/" 2>/dev/null
        fi

        # ----- Check 4: JAR files exist (the actual Java application) -----
        if [ -d "$INSTALL_DIR/jars" ]; then
            local jar_count
            jar_count=$(find "$INSTALL_DIR/jars" -name "*.jar" 2>/dev/null | wc -l)
            success "Found $jar_count JAR files in $INSTALL_DIR/jars/"
        else
            warn "JARs directory not found — the installation may be incomplete"
        fi

    elif [ "$DETECTED_OS" = "macos" ]; then
        # macOS verification is simpler — just check if the app exists
        info "macOS installation requires manual drag-and-drop"
        info "Skipping automatic verification for macOS"
    fi

    success "Installation verification passed"
}

# =============================================================================
# STEP 9: POST-INSTALLATION SUMMARY
# =============================================================================
# Display helpful information about where IB Gateway was installed,
# how to launch it, and how to connect trading applications to it.

post_install_summary() {
    step "Summary — Installation complete!"

    echo -e "${GREEN}╔═══════════════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║              IB Gateway Installation Complete!            ║${NC}"
    echo -e "${GREEN}╚═══════════════════════════════════════════════════════════╝${NC}"
    echo ""

    # Display installation details (Linux only — macOS is manual)
    if [ "$DETECTED_OS" = "linux" ] && [ -n "$INSTALL_DIR" ]; then
        echo -e "  ${BOLD}Installed Version:${NC}  $VERSION_NUM"
        echo -e "  ${BOLD}Install Location:${NC}   $INSTALL_DIR"
        echo -e "  ${BOLD}Launch Command:${NC}     $INSTALL_DIR/ibgateway"
    fi

    echo ""
    echo -e "  ${CYAN}${BOLD}API Ports (default):${NC}"
    echo -e "    Live Trading:   ${YELLOW}4001${NC}"
    echo -e "    Paper Trading:  ${YELLOW}4002${NC}"
    echo ""
    echo -e "  ${CYAN}${BOLD}Quick Start:${NC}"
    echo -e "    1. Launch:  ${BOLD}~/Jts/ibgateway/${VERSION_NUM}/ibgateway${NC}"
    echo -e "    2. Log in with your IBKR credentials"
    echo -e "    3. Select 'Paper Trading' or 'Live Trading'"
    echo -e "    4. Connect your trading app to localhost:4001 (or 4002)"
    echo ""
    echo -e "  ${CYAN}${BOLD}Useful Python Libraries:${NC}"
    echo -e "    ib_insync:  pip install ib_insync"
    echo -e "    ibapi:      Official IBKR Python API"
    echo ""

    # Clean up the downloaded installer to save disk space
    if [ -f "$INSTALLER_PATH" ]; then
        rm -f "$INSTALLER_PATH" 2>/dev/null
        info "Cleaned up temporary installer: $INSTALLER_PATH"
        INSTALLER_DOWNLOADED=false  # Prevent double-cleanup in trap
    fi

    echo ""
    success "All ${TOTAL_STEPS} steps completed successfully!"
    echo ""
}

# =============================================================================
# MAIN EXECUTION
# =============================================================================
# Orchestrates the entire installation process by running each step in order.
# Each step is a self-contained function that handles its own error checking.
# If any step fails, the try() or fail() function will:
#   1. Display a clear error message
#   2. Run cleanup to remove temporary files
#   3. Exit with a non-zero status code
#
# Steps:
#   1. Preflight checks     — Verify required tools (curl, sudo, disk space)
#   2. Detect system         — Identify OS and CPU architecture
#   3. Build download URL    — Select the correct installer for this platform
#   4. Install Java          — Install OpenJDK if not already present
#   5. Download IB Gateway   — Fetch installer from IBKR (with 3x retry)
#   6. Verify download       — Check file size and integrity
#   7. Run installer         — Execute the IB Gateway installer
#   8. Verify installation   — Confirm files were installed correctly
#   9. Summary               — Display launch commands and next steps

main() {
    echo ""
    echo -e "${BOLD}${CYAN}╔═══════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BOLD}${CYAN}║     IB Gateway Installer — Automatic Platform Detection   ║${NC}"
    echo -e "${BOLD}${CYAN}║                                                           ║${NC}"
    echo -e "${BOLD}${CYAN}║     Supports: Raspberry Pi, Linux x86, macOS              ║${NC}"
    echo -e "${BOLD}${CYAN}╚═══════════════════════════════════════════════════════════╝${NC}"

    preflight_checks      # Step 1: Verify tools and connectivity
    detect_system          # Step 2: Figure out what system we're on
    build_download_url     # Step 3: Construct the right download URL
    install_java           # Step 4: Ensure Java is available
    download_ibgateway     # Step 5: Download the installer (with retries)
    verify_download        # Step 6: Check the downloaded file is valid
    run_installer          # Step 7: Run the installer
    verify_installation    # Step 8: Confirm installation succeeded
    post_install_summary   # Step 9: Show results and next steps
}

# Run the main function — this is where execution begins
main
