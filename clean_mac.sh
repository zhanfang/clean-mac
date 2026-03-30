#!/bin/bash

# clean_mac.sh - A script to clean up macOS system and development caches

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Default values
MODE="interactive" # Options: analyze, clean, interactive, uninstall
SKIP_CONFIRM="false"
APP_TO_UNINSTALL=""

# Helper function for printing
print_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check for sudo
if [ "$EUID" -ne 0 ]; then
    print_warning "Running without sudo. System-level cleanup will be skipped."
    SUDO_USER=$(whoami)
else
    # If running as root, SUDO_USER should be set. If not (e.g. logged in as root), use root (risky for user home).
    if [ -z "$SUDO_USER" ]; then
        SUDO_USER="root"
    fi
fi

# Function to show help
show_help() {
    echo "Usage: sudo ./clean_mac.sh [options]"
    echo
    echo "Options:"
    echo "  -a, --analyze               Only analyze disk usage without deleting anything."
    echo "  -c, --clean                 Run cleanup directly (interactive by default)."
    echo "  -f, --force                 Skip confirmation prompts (dangerous)."
    echo "  -u, --uninstall <App Name>  Deep uninstall an application and its leftovers."
    echo "  -i, --install               Install script to /usr/local/bin/clean-mac."
    echo "  -h, --help                  Show this help message."
    echo
    echo "Examples:"
    echo "  sudo ./clean_mac.sh                 # Run in interactive mode (recommended)"
    echo "  sudo ./clean_mac.sh --analyze       # Check space usage"
    echo "  sudo ./clean_mac.sh --uninstall 'Google Chrome'"
    echo
}

# Parse arguments
while [[ "$#" -gt 0 ]]; do
    case $1 in
        -h|--help) show_help; exit 0 ;;
        -a|--analyze) MODE="analyze" ;;
        -c|--clean) MODE="clean" ;;
        -f|--force) SKIP_CONFIRM="true" ;;
        -i|--install) MODE="install" ;;
        -u|--uninstall) 
            MODE="uninstall"
            if [ -n "$2" ] && [ ${2:0:1} != "-" ]; then
                APP_TO_UNINSTALL="$2"
                shift
            else
                print_error "Error: Argument for $1 is missing" >&2
                exit 1
            fi
            ;;
        *) echo "Unknown parameter passed: $1"; show_help; exit 1 ;;
    esac
    shift
done

# Function to calculate directory size
get_size() {
    local dir="$1"
    if [ -d "$dir" ]; then
        du -sh "$dir" 2>/dev/null | cut -f1
    else
        echo "0B"
    fi
}

# Function to analyze disk usage
analyze_space() {
    print_info "Analyzing Disk Usage..."
    
    echo -e "\n${BLUE}=== System Directories ===${NC}"
    echo "  /Library/Caches: $(get_size "/Library/Caches")"
    echo "  /Library/Logs: $(get_size "/Library/Logs")"
    echo "  /var/log: $(get_size "/var/log")"
    
    if [ -n "$SUDO_USER" ]; then
        USER_HOME=$(eval echo "~$SUDO_USER")
        echo -e "\n${BLUE}=== User Directories ($SUDO_USER) ===${NC}"
        echo "  User Caches (~/Library/Caches): $(get_size "$USER_HOME/Library/Caches")"
        echo "  User Logs (~/Library/Logs): $(get_size "$USER_HOME/Library/Logs")"
        echo "  Trash (~/.Trash): $(get_size "$USER_HOME/.Trash")"
        echo "  Downloads (~/Downloads): $(get_size "$USER_HOME/Downloads")"
        
        echo -e "\n${BLUE}=== Development Tools ===${NC}"
        echo "  Xcode DerivedData: $(get_size "$USER_HOME/Library/Developer/Xcode/DerivedData")"
        echo "  Xcode Archives: $(get_size "$USER_HOME/Library/Developer/Xcode/Archives")"
        echo "  Gradle Caches: $(get_size "$USER_HOME/.gradle/caches")"
        
        echo -e "\n${BLUE}=== Browser Caches ===${NC}"
        echo "  Chrome Cache: $(get_size "$USER_HOME/Library/Caches/Google/Chrome")"
        echo "  Safari Cache: $(get_size "$USER_HOME/Library/Caches/com.apple.Safari")"
        echo "  Firefox Cache: $(get_size "$USER_HOME/Library/Caches/Firefox")"
        
        echo -e "\n${BLUE}=== Top 5 Largest Folders in Home Directory ===${NC}"
        du -h -d 2 "$USER_HOME" 2>/dev/null | sort -hr | head -n 5
    fi
    
    echo -e "\n${YELLOW}Note: This analysis shows potential cleanup targets.${NC}"
}

# Function to confirm action
confirm_action() {
    local message="$1"
    if [ "$SKIP_CONFIRM" == "true" ]; then
        return 0
    fi
    
    read -p "$message (y/n): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        return 1
    fi
    return 0
}

# Function to uninstall app
uninstall_app() {
    local app_name="$1"
    print_info "Searching for application: $app_name..."

    USER_HOME=$(eval echo "~$SUDO_USER")

    # 1. Find the .app file
    # We look in /Applications and ~/Applications
    local app_path=""
    if [ -d "/Applications/$app_name.app" ]; then
        app_path="/Applications/$app_name.app"
    elif [ -d "$USER_HOME/Applications/$app_name.app" ]; then
        app_path="$USER_HOME/Applications/$app_name.app"
    else
        # Try case-insensitive search or partial match
        local found_apps=$(find /Applications "$USER_HOME/Applications" -maxdepth 2 -name "*$app_name*.app" 2>/dev/null)
        if [ -n "$found_apps" ]; then
            # If multiple found, pick the first one or ask? For now, pick first.
            app_path=$(echo "$found_apps" | head -n 1)
            print_info "Found similar app: $app_path"
        else
            print_warning "Application '$app_name' not found in standard locations."
            if ! confirm_action "Do you want to search for leftovers by name only?"; then
                return
            fi
        fi
    fi

    local bundle_id=""
    if [ -n "$app_path" ]; then
        print_success "Found Application: $app_path"
        # 2. Get Bundle ID
        if command -v mdls &> /dev/null; then
            bundle_id=$(mdls -name kMDItemCFBundleIdentifier -r "$app_path")
        fi
        
        # Fallback if mdls fails or returns null
        if [ -z "$bundle_id" ] || [ "$bundle_id" == "(null)" ]; then
            # Try reading Info.plist directly
            if [ -f "$app_path/Contents/Info.plist" ]; then
                 if command -v plutil &> /dev/null; then
                     bundle_id=$(plutil -extract CFBundleIdentifier raw -o - "$app_path/Contents/Info.plist" 2>/dev/null)
                 else
                     bundle_id=$(defaults read "$app_path/Contents/Info" CFBundleIdentifier 2>/dev/null)
                 fi
            fi
        fi
    fi

    if [ -n "$bundle_id" ] && [ "$bundle_id" != "(null)" ]; then
        print_info "Detected Bundle ID: $bundle_id"
    else
        print_warning "Could not detect Bundle ID. Search will be limited to App Name."
        bundle_id=""
    fi

    # 3. Find related files
    print_info "Scanning for associated files..."
    local files_to_delete=()

    # If we have the app path, add it to delete list
    if [ -n "$app_path" ]; then
        files_to_delete+=("$app_path")
    fi

    # Search locations
    local search_dirs=(
        "$USER_HOME/Library/Application Support"
        "$USER_HOME/Library/Caches"
        "$USER_HOME/Library/Preferences"
        "$USER_HOME/Library/Saved Application State"
        "$USER_HOME/Library/Logs"
        "$USER_HOME/Library/Containers"
        "$USER_HOME/Library/Cookies"
        "/Library/Application Support"
        "/Library/Caches"
        "/Library/Preferences"
        "/Library/Logs"
    )

    for dir in "${search_dirs[@]}"; do
        if [ -d "$dir" ]; then
            # Search by Bundle ID
            if [ -n "$bundle_id" ]; then
                 while IFS= read -r file; do
                    if [ -n "$file" ]; then
                        files_to_delete+=("$file")
                    fi
                 done < <(find "$dir" -maxdepth 2 -name "*$bundle_id*" 2>/dev/null)
            fi
            
            # Search by App Name (be careful with common names)
            # Remove spaces from app name for search? Or keep them?
            # Searching for "Google Chrome" might miss "Google/Chrome" folder structure.
            # So we search for the exact name or "Name" inside "Vendor/Name"
            
            # Simple name match
            while IFS= read -r file; do
                if [ -n "$file" ]; then
                    # Avoid duplicates
                    local exists=false
                    for e in "${files_to_delete[@]}"; do
                        if [ "$e" == "$file" ]; then exists=true; break; fi
                    done
                    if [ "$exists" == "false" ]; then
                        files_to_delete+=("$file")
                    fi
                fi
            done < <(find "$dir" -maxdepth 2 -name "*$app_name*" 2>/dev/null)
        fi
    done

    # 4. Show summary and confirm
    if [ ${#files_to_delete[@]} -eq 0 ]; then
        print_warning "No files found to delete for '$app_name'."
        return
    fi

    echo -e "\n${RED}=== Files to be deleted ===${NC}"
    for file in "${files_to_delete[@]}"; do
        echo "$file"
    done
    echo -e "${RED}===========================${NC}"
    
    echo -e "\nTotal items found: ${#files_to_delete[@]}"

    if confirm_action "Are you sure you want to DELETE these files?"; then
        for file in "${files_to_delete[@]}"; do
            if [ -e "$file" ]; then
                rm -rf "$file"
                echo "Deleted: $file"
            fi
        done
        print_success "Uninstallation complete."
    else
        print_info "Uninstallation cancelled."
    fi
}

# Function to install the script
install_script() {
    # Get absolute path of the current script
    local script_path
    script_path=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")
    local target_path="/usr/local/bin/clean-mac"

    print_info "Installing clean-mac..."
    print_info "Source: $script_path"
    print_info "Target: $target_path"

    # Check if /usr/local/bin exists
    if [ ! -d "/usr/local/bin" ]; then
        print_warning "/usr/local/bin does not exist. Creating it..."
        if [ "$EUID" -ne 0 ]; then
             print_error "Permission denied. Please run with sudo."
             exit 1
        fi
        mkdir -p "/usr/local/bin"
    fi

    # Create symlink
    if [ "$EUID" -ne 0 ]; then
        print_error "Permission denied. Installation requires sudo privileges."
        echo "Try running: sudo $0 --install"
        exit 1
    fi

    # Remove existing link or file
    if [ -L "$target_path" ] || [ -f "$target_path" ]; then
        rm "$target_path"
    fi

    ln -s "$script_path" "$target_path"
    chmod +x "$script_path"

    if [ -L "$target_path" ]; then
        print_success "Installed successfully!"
        echo "You can now run 'clean-mac' from anywhere in your terminal."
    else
        print_error "Installation failed."
        exit 1
    fi
}

# Function to clean system caches and logs
clean_system() {
    print_info "Cleaning System Caches and Logs..."
    
    # Safety Check: Explain what is being deleted
    echo "Targets: /Library/Caches, /Library/Logs, /var/log, DNS Cache, Inactive Memory"
    if ! confirm_action "Proceed with System Cleanup?"; then
        print_warning "Skipping System Cleanup."
        return
    fi

    # System Caches
    if [ -d "/Library/Caches" ]; then
        rm -rf /Library/Caches/*
        print_success "Cleared /Library/Caches"
    fi

    # System Logs
    if [ -d "/Library/Logs" ]; then
        rm -rf /Library/Logs/*
        print_success "Cleared /Library/Logs"
    fi
    
    if [ -d "/var/log" ]; then
        rm -rf /var/log/*
        print_success "Cleared /var/log"
    fi

    # Flush DNS Cache
    dscacheutil -flushcache
    killall -HUP mDNSResponder
    print_success "Flushed DNS Cache"

    # Purge Memory
    purge
    print_success "Purged Inactive Memory"
}

# Function to clean user caches and logs
clean_user() {
    print_info "Cleaning User Caches and Logs..."
    
    # User Caches
    # We need to find the actual user home directory since we are running as root (sudo)
    # SUDO_USER holds the name of the user who invoked sudo
    if [ -n "$SUDO_USER" ]; then
        USER_HOME=$(eval echo "~$SUDO_USER")
        
        echo "Targets: $USER_HOME/Library/Caches, $USER_HOME/Library/Logs, $USER_HOME/.Trash"
        if ! confirm_action "Proceed with User Cleanup?"; then
            print_warning "Skipping User Cleanup."
            return
        fi

        if [ -d "$USER_HOME/Library/Caches" ]; then
            rm -rf "$USER_HOME/Library/Caches/*"
            print_success "Cleared User Caches ($USER_HOME/Library/Caches)"
        fi
        
        if [ -d "$USER_HOME/Library/Logs" ]; then
            rm -rf "$USER_HOME/Library/Logs/*"
            print_success "Cleared User Logs ($USER_HOME/Library/Logs)"
        fi
        
        # Empty Trash
        if [ -d "$USER_HOME/.Trash" ]; then
            # Use find to delete all files including hidden ones, but avoid deleting .Trash itself
            # rm -rf "$USER_HOME/.Trash/*" misses hidden files like .DS_Store or other dotfiles
            # Also, sometimes permissions can be tricky.
            
            print_info "Emptying Trash..."
            # Check if Trash is empty first
            if [ -z "$(ls -A "$USER_HOME/.Trash")" ]; then
                print_info "Trash is already empty."
            else
                # Delete all files and hidden files inside .Trash
                # rm -rf "$USER_HOME/.Trash"/* "$USER_HOME/.Trash"/.[!.]* 2>/dev/null
                # Attempt to delete contents of ~/.Trash
                # Note: find -delete is depth-first and handles dotfiles
                find "$USER_HOME/.Trash" -mindepth 1 -delete 2>/dev/null
                
                # Double check with rm -rf for stubborn files if find fails (e.g. permission on parent dir)
                rm -rf "$USER_HOME/.Trash"/* "$USER_HOME/.Trash"/.[!.]* 2>/dev/null

                # Check if still empty
                if [ -z "$(ls -A "$USER_HOME/.Trash")" ]; then
                     print_success "Emptied User Trash"
                else
                     print_warning "Some items in Trash could not be deleted (likely permission issues, locked, or in use)."
                fi
                
                # Optional: Restart Dock or Finder to refresh UI (can be annoying)
                # killall Dock
            fi
        fi
    else
        print_warning "Could not determine real user. Skipping user-specific cleanup."
    fi
}

# Function to clean development tools
clean_dev() {
    print_info "Cleaning Development Tools..."

    if [ -n "$SUDO_USER" ]; then
        USER_HOME=$(eval echo "~$SUDO_USER")
        
        echo "Targets: Xcode DerivedData, Homebrew, npm/yarn/gradle/cocoapods/composer caches"
        if ! confirm_action "Proceed with Development Tools Cleanup?"; then
            print_warning "Skipping Development Tools Cleanup."
            return
        fi

        # Xcode DerivedData
        if [ -d "$USER_HOME/Library/Developer/Xcode/DerivedData" ]; then
            rm -rf "$USER_HOME/Library/Developer/Xcode/DerivedData/*"
            print_success "Cleared Xcode DerivedData"
        fi
        
        # Xcode Archives (Optional - often users want to keep these, so maybe skipping or asking is better. 
        # For a general script, let's stick to DerivedData which is always safe to delete)
        
        # Homebrew
        if command -v brew &> /dev/null; then
            # Run as the user, not root
            sudo -u "$SUDO_USER" brew cleanup -s
            print_success "Ran 'brew cleanup'"
        fi
        
        # Node/NPM
        if command -v npm &> /dev/null; then
             # Run as the user, not root
            sudo -u "$SUDO_USER" npm cache clean --force
            print_success "Cleaned npm cache"
        fi
        
        # Yarn
        if command -v yarn &> /dev/null; then
             # Run as the user, not root
            sudo -u "$SUDO_USER" yarn cache clean
            print_success "Cleaned yarn cache"
        fi
        
        # Gradle
        if [ -d "$USER_HOME/.gradle/caches" ]; then
            rm -rf "$USER_HOME/.gradle/caches/*"
            print_success "Cleaned Gradle caches"
        fi

        # CocoaPods
        if command -v pod &> /dev/null; then
            sudo -u "$SUDO_USER" pod cache clean --all
            print_success "Cleaned CocoaPods cache"
        fi

        # Composer
        if command -v composer &> /dev/null; then
            sudo -u "$SUDO_USER" composer clear-cache
            print_success "Cleaned Composer cache"
        fi

        # Docker (Optional - requires user confirmation usually, but safe to remove unused data)
        # We'll skip aggressive prune but maybe just mention it or run a safer version?
        # Let's stick to safe caches for now. Docker prune can delete stopped containers which user might want.
        # So I will NOT add docker prune automatically.

    fi
}

# Function to clean browsers
clean_browsers() {
    print_info "Cleaning Browser Caches..."
    
    if [ -n "$SUDO_USER" ]; then
        USER_HOME=$(eval echo "~$SUDO_USER")
        
        echo "Targets: Chrome, Safari, Firefox Caches"
        if ! confirm_action "Proceed with Browser Cache Cleanup?"; then
            print_warning "Skipping Browser Cache Cleanup."
            return
        fi

        # Chrome
        if [ -d "$USER_HOME/Library/Caches/Google/Chrome" ]; then
            rm -rf "$USER_HOME/Library/Caches/Google/Chrome/*"
            print_success "Cleared Chrome Cache"
        fi
        
        # Safari (Partial)
        if [ -d "$USER_HOME/Library/Caches/com.apple.Safari" ]; then
            rm -rf "$USER_HOME/Library/Caches/com.apple.Safari/*"
            print_success "Cleared Safari Cache"
        fi
        
        # Firefox
        if [ -d "$USER_HOME/Library/Caches/Firefox" ]; then
             rm -rf "$USER_HOME/Library/Caches/Firefox/*"
             print_success "Cleared Firefox Cache"
        fi
    fi
}

# Main execution
echo "==================================================="
echo "   Starting macOS Cleanup Script"
echo "==================================================="

if [ "$MODE" == "analyze" ]; then
    analyze_space
    exit 0
fi

if [ "$MODE" == "uninstall" ]; then
    uninstall_app "$APP_TO_UNINSTALL"
    exit 0
fi

if [ "$MODE" == "install" ]; then
    install_script
    exit 0
fi

if [ "$MODE" == "interactive" ]; then
     analyze_space
     echo "---------------------------------------------------"
     if ! confirm_action "Do you want to proceed with cleanup?"; then
        echo "Exiting."
        exit 0
     fi
     # If user says yes, we proceed to clean_* functions which will ask individually
fi

clean_system
clean_user
clean_dev
clean_browsers

echo "==================================================="
echo "   Cleanup Completed Successfully!"
echo "==================================================="
