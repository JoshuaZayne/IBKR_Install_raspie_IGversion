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
# Repository: https://github.com/JoshuaZayne/IBKR_Install_raspie_IGversion
# =============================================================================

set -e  # Exit immediately if any command fails

# =============================================================================
# CONFIGURATION
# =============================================================================

# Base URL where IBKR hosts all IB Gateway installer downloads
IBKR_BASE_URL="https://download2.interactivebrokers.com/installers/ibgateway"

# Default to the stable version (less frequent updates, more reliable)
# Can be overridden with --latest flag
VERSION_TRACK="stable"

# Temporary location to store the downloaded installer before running it
DOWNLOAD_DIR="/tmp"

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
NC='\033[0m'  # No Color — resets formatting back to default

# Print an informational message in blue
info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

# Print a success message in green
success() {
    echo -e "${GREEN}[OK]${NC} $1"
}

# Print a warning message in yellow
warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

# Print an error message in red and exit the script with a failure code
error() {
    echo -e "${RED}[ERROR]${NC} $1"
    exit 1
}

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
# SYSTEM DETECTION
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
    echo ""
    echo -e "${CYAN}=== IB Gateway Installer ===${NC}"
    echo -e "${CYAN}=== Automatic Platform Detection ===${NC}"
    echo ""

    # -------------------------------------------------------------------------
    # Detect the operating system using uname -s
    # uname -s returns: "Linux", "Darwin" (macOS), "MINGW*" (Windows Git Bash)
    # -------------------------------------------------------------------------
    OS_RAW=$(uname -s)
    info "Detected operating system: $OS_RAW"

    case "$OS_RAW" in
        Linux)
            DETECTED_OS="linux"
            ;;
        Darwin)
            DETECTED_OS="macos"
            ;;
        MINGW*|CYGWIN*|MSYS*)
            # Windows environments (Git Bash, Cygwin, MSYS2)
            # We detect this but don't support .exe installation from bash
            error "Windows detected. Please download the .exe installer directly from:
       https://www.interactivebrokers.com/en/trading/ibgateway-stable.php"
            ;;
        *)
            error "Unsupported operating system: $OS_RAW
       This script supports Linux and macOS only."
            ;;
    esac

    # -------------------------------------------------------------------------
    # Detect CPU architecture using uname -m
    # Common values:
    #   x86_64          — Standard Intel/AMD 64-bit (most desktops/laptops)
    #   aarch64 / arm64 — ARM 64-bit (Raspberry Pi 3/4/5, Apple Silicon)
    #   armv7l          — ARM 32-bit (older Raspberry Pi models)
    # -------------------------------------------------------------------------
    ARCH_RAW=$(uname -m)
    info "Detected CPU architecture: $ARCH_RAW"

    case "$ARCH_RAW" in
        x86_64|amd64)
            # Standard 64-bit Intel or AMD processor
            DETECTED_ARCH="x64"
            ;;
        aarch64|arm64)
            # 64-bit ARM processor (Raspberry Pi 3/4/5 running 64-bit OS,
            # or Apple Silicon Macs)
            DETECTED_ARCH="arm"
            ;;
        armv7l|armhf)
            # 32-bit ARM — Raspberry Pi running a 32-bit OS
            # IB Gateway does NOT provide a 32-bit ARM build
            error "32-bit ARM detected ($ARCH_RAW).
       IB Gateway only supports 64-bit ARM (aarch64).
       Please install a 64-bit OS on your Raspberry Pi.
       For Raspberry Pi OS: use the 64-bit version from https://www.raspberrypi.com/software/"
            ;;
        *)
            error "Unsupported CPU architecture: $ARCH_RAW
       IB Gateway supports x86_64 and ARM64 only."
            ;;
    esac

    # -------------------------------------------------------------------------
    # Print a summary of the Raspberry Pi detection
    # We check for common Pi indicators to give the user a friendlier message
    # -------------------------------------------------------------------------
    if [ "$DETECTED_OS" = "linux" ] && [ "$DETECTED_ARCH" = "arm" ]; then
        # Check if this is specifically a Raspberry Pi by looking at device
        # model info in /proc/device-tree/model (standard on Pi devices)
        if [ -f /proc/device-tree/model ]; then
            PI_MODEL=$(cat /proc/device-tree/model 2>/dev/null | tr -d '\0')
            success "Raspberry Pi detected: $PI_MODEL"
        else
            success "ARM64 Linux device detected (compatible with Raspberry Pi builds)"
        fi
    fi

    # -------------------------------------------------------------------------
    # Display the system summary before proceeding
    # -------------------------------------------------------------------------
    echo ""
    info "System Summary:"
    info "  OS:           $DETECTED_OS"
    info "  Architecture: $DETECTED_ARCH ($ARCH_RAW)"
    info "  Version:      $VERSION_TRACK"
}

# =============================================================================
# BUILD DOWNLOAD URL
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
    # Determine the platform-specific filename suffix and file extension
    case "${DETECTED_OS}-${DETECTED_ARCH}" in
        linux-x64)
            PLATFORM_SUFFIX="linux-x64"
            FILE_EXT="sh"
            ;;
        linux-arm)
            PLATFORM_SUFFIX="linux-arm"
            FILE_EXT="sh"
            ;;
        macos-x64)
            # Note: macOS Intel uses "macosx" (with trailing x) in the URL
            PLATFORM_SUFFIX="macosx-x64"
            FILE_EXT="dmg"
            ;;
        macos-arm)
            # macOS ARM uses "macos" (without trailing x) in the URL
            PLATFORM_SUFFIX="macos-arm"
            FILE_EXT="dmg"
            ;;
        *)
            error "No IB Gateway build available for: ${DETECTED_OS}-${DETECTED_ARCH}"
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

    echo ""
    info "Download URL: $DOWNLOAD_URL"
    info "Installer will be saved to: $INSTALLER_PATH"
}

# =============================================================================
# JAVA INSTALLATION
# =============================================================================
# IB Gateway is a Java application and requires a Java Runtime Environment (JRE)
# to run. This function checks if Java is already installed and installs it
# if it's missing.
#
# On Raspberry Pi / Debian / Ubuntu, we use OpenJDK from the system package
# manager. On macOS, we guide the user to install it via Homebrew.

install_java() {
    echo ""
    info "Checking for Java installation..."

    if command -v java &> /dev/null; then
        # Java is already installed — display the version for reference
        JAVA_VERSION=$(java -version 2>&1 | head -1)
        success "Java is already installed: $JAVA_VERSION"
        return 0
    fi

    # Java is not installed — attempt to install it automatically
    warn "Java is not installed. Attempting to install OpenJDK..."

    if [ "$DETECTED_OS" = "linux" ]; then
        # ---------------------------------------------------------------
        # Linux: Use the system package manager to install OpenJDK
        # We check for apt (Debian/Ubuntu/Raspberry Pi OS) and dnf/yum
        # (Fedora/RHEL/CentOS) in order of likelihood for Pi users
        # ---------------------------------------------------------------
        if command -v apt &> /dev/null; then
            # Debian-based systems (Raspberry Pi OS, Ubuntu, Debian)
            info "Using apt to install default-jdk..."
            sudo apt update
            sudo apt install -y default-jdk
        elif command -v dnf &> /dev/null; then
            # Fedora / RHEL 8+ / CentOS Stream
            info "Using dnf to install java-latest-openjdk..."
            sudo dnf install -y java-latest-openjdk
        elif command -v yum &> /dev/null; then
            # Older RHEL / CentOS
            info "Using yum to install java-latest-openjdk..."
            sudo yum install -y java-latest-openjdk
        elif command -v pacman &> /dev/null; then
            # Arch Linux / Manjaro
            info "Using pacman to install jdk-openjdk..."
            sudo pacman -S --noconfirm jdk-openjdk
        else
            error "Could not find a supported package manager (apt, dnf, yum, pacman).
       Please install Java manually and re-run this script."
        fi
    elif [ "$DETECTED_OS" = "macos" ]; then
        # ---------------------------------------------------------------
        # macOS: Use Homebrew to install OpenJDK
        # ---------------------------------------------------------------
        if command -v brew &> /dev/null; then
            info "Using Homebrew to install OpenJDK..."
            brew install openjdk
        else
            error "Homebrew not found. Please install Java manually:
       1. Install Homebrew: https://brew.sh
       2. Run: brew install openjdk
       3. Re-run this script."
        fi
    fi

    # Verify that Java was installed successfully
    if command -v java &> /dev/null; then
        JAVA_VERSION=$(java -version 2>&1 | head -1)
        success "Java installed successfully: $JAVA_VERSION"
    else
        error "Java installation failed. Please install Java manually and re-run this script."
    fi
}

# =============================================================================
# DOWNLOAD IB GATEWAY
# =============================================================================
# Download the IB Gateway installer using curl. We use the -L flag to follow
# any HTTP redirects (IBKR's CDN may redirect to a different server).

download_ibgateway() {
    echo ""
    info "Downloading IB Gateway ($VERSION_TRACK, $PLATFORM_SUFFIX)..."

    # Check that curl is available (it should be on most systems)
    if ! command -v curl &> /dev/null; then
        error "curl is not installed. Please install curl and re-run this script.
       On Debian/Ubuntu: sudo apt install curl"
    fi

    # Download the installer
    #   -L : Follow redirects (IBKR CDN may redirect)
    #   -o : Save to the specified file path
    #   -# : Show a progress bar instead of the default progress meter
    if curl -L -# -o "$INSTALLER_PATH" "$DOWNLOAD_URL"; then
        success "Download complete: $INSTALLER_PATH"
    else
        error "Download failed. Please check your internet connection and try again.
       URL: $DOWNLOAD_URL"
    fi

    # Verify the downloaded file is not empty (a common sign of a failed download)
    if [ ! -s "$INSTALLER_PATH" ]; then
        error "Downloaded file is empty. The download URL may have changed.
       Please check: https://www.interactivebrokers.com/en/trading/ibgateway-stable.php"
    fi

    # Get the file size for display
    FILE_SIZE=$(du -h "$INSTALLER_PATH" | cut -f1)
    info "Downloaded file size: $FILE_SIZE"
}

# =============================================================================
# INSTALL IB GATEWAY
# =============================================================================
# Run the downloaded installer. On Linux, this is a shell script (.sh) that
# extracts and installs IB Gateway. On macOS, we mount the .dmg disk image.

install_ibgateway() {
    echo ""
    info "Installing IB Gateway..."

    if [ "$DETECTED_OS" = "linux" ]; then
        # -------------------------------------------------------------------
        # Linux installation: The .sh installer is a self-extracting archive
        # that unpacks IB Gateway into ~/Jts/ibgateway/<version>/
        # -------------------------------------------------------------------

        # Make the installer executable
        chmod +x "$INSTALLER_PATH"

        # Run the installer
        # The installer will extract files and set up IB Gateway
        if bash "$INSTALLER_PATH"; then
            success "IB Gateway installed successfully!"
        else
            error "Installation failed. Try running the installer manually:
       bash $INSTALLER_PATH"
        fi

    elif [ "$DETECTED_OS" = "macos" ]; then
        # -------------------------------------------------------------------
        # macOS installation: Mount the .dmg and guide the user
        # macOS .dmg files require manual drag-and-drop, so we mount it
        # and tell the user what to do next
        # -------------------------------------------------------------------
        info "Mounting disk image..."
        hdiutil attach "$INSTALLER_PATH"
        echo ""
        warn "Please complete the installation by dragging IB Gateway to"
        warn "your Applications folder in the Finder window that opened."
        echo ""
        info "After installation, you can unmount with:"
        info "  hdiutil detach /Volumes/IB\\ Gateway*"
    fi
}

# =============================================================================
# POST-INSTALLATION SUMMARY
# =============================================================================
# After installation, display helpful information about where IB Gateway was
# installed and how to use it.

post_install_summary() {
    echo ""
    echo -e "${CYAN}=============================================${NC}"
    echo -e "${CYAN}  Installation Complete!${NC}"
    echo -e "${CYAN}=============================================${NC}"
    echo ""

    # On Linux, find the installed version directory
    if [ "$DETECTED_OS" = "linux" ]; then
        # IB Gateway installs to ~/Jts/ibgateway/<version_number>/
        # Find the most recently modified directory to get the version
        INSTALL_DIR=$(find ~/Jts/ibgateway -maxdepth 1 -mindepth 1 -type d 2>/dev/null | sort -V | tail -1)

        if [ -n "$INSTALL_DIR" ]; then
            VERSION_NUM=$(basename "$INSTALL_DIR")
            echo -e "  ${GREEN}Installed Version:${NC}  $VERSION_NUM"
            echo -e "  ${GREEN}Install Location:${NC}   $INSTALL_DIR"
            echo -e "  ${GREEN}Launch Command:${NC}     $INSTALL_DIR/ibgateway"
        else
            warn "Could not locate the installation directory."
            info "Check ~/Jts/ibgateway/ for the installed version."
        fi
    fi

    echo ""
    echo -e "  ${CYAN}API Ports (default):${NC}"
    echo -e "    Live Trading:   ${YELLOW}4001${NC}"
    echo -e "    Paper Trading:  ${YELLOW}4002${NC}"
    echo ""
    echo -e "  ${CYAN}Useful Python Libraries for IB Gateway:${NC}"
    echo -e "    ib_insync:  pip install ib_insync"
    echo -e "    ibapi:      Official IBKR Python API"
    echo ""

    # Clean up the downloaded installer to save disk space
    if [ -f "$INSTALLER_PATH" ]; then
        rm -f "$INSTALLER_PATH"
        info "Cleaned up temporary installer: $INSTALLER_PATH"
    fi

    echo ""
    success "You're all set! Launch IB Gateway and log in to start trading."
    echo ""
}

# =============================================================================
# MAIN EXECUTION
# =============================================================================
# Run all steps in sequence:
#   1. Detect the OS and CPU architecture
#   2. Build the correct download URL for this platform
#   3. Install Java if it's not already present
#   4. Download the IB Gateway installer
#   5. Run the installer
#   6. Display a summary with next steps

main() {
    detect_system       # Step 1: Figure out what system we're on
    build_download_url  # Step 2: Construct the right download URL
    install_java        # Step 3: Ensure Java is available
    download_ibgateway  # Step 4: Download the installer
    install_ibgateway   # Step 5: Run the installer
    post_install_summary # Step 6: Show results and next steps
}

# Run the main function
main
