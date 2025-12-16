#!/bin/bash

# Color codes for beautiful output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
NC='\033[0m' # No Color
BOLD='\033[1m'

# Box drawing characters
BOX_TOP="╔════════════════════════════════════════════════════════════════╗"
BOX_MID="╠════════════════════════════════════════════════════════════════╣"
BOX_BOT="╚════════════════════════════════════════════════════════════════╝"
BOX_SIDE="║"

# Function to print a header
print_header() {
  echo -e "${CYAN}${BOX_TOP}${NC}"
  echo -e "${CYAN}${BOX_SIDE}${WHITE}${BOLD}          SSL Certificate Renewal Script${NC}                 ${CYAN}${BOX_SIDE}${NC}"
  echo -e "${CYAN}${BOX_SIDE}${MAGENTA}               $(date '+%Y-%m-%d %H:%M:%S')${NC}                       ${CYAN}${BOX_SIDE}${NC}"
  echo -e "${CYAN}${BOX_BOT}${NC}"
  echo ""
}

# Function to print section separator
print_separator() {
  echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
}

# Function to print status messages
print_status() {
  local type="$1"
  local message="$2"
  
  case "$type" in
    "info")
      echo -e "${BLUE}ℹ${NC}  ${WHITE}${message}${NC}"
      ;;
    "success")
      echo -e "${GREEN}✓${NC}  ${GREEN}${message}${NC}"
      ;;
    "warning")
      echo -e "${YELLOW}⚠${NC}  ${YELLOW}${message}${NC}"
      ;;
    "error")
      echo -e "${RED}✗${NC}  ${RED}${BOLD}${message}${NC}"
      ;;
    "progress")
      echo -e "${CYAN}➜${NC}  ${CYAN}${message}${NC}"
      ;;
    "expired")
      echo -e "${RED}⏱${NC}  ${RED}${BOLD}${message}${NC}"
      ;;
  esac
}

print_header

# Check for root privileges
if [ "$EUID" -ne 0 ]; then
  print_status "error" "This script must be run as root!"
  echo ""
  exit 1
fi

print_status "success" "Running with root privileges"
echo ""

# Remove the README file if it exists
if [ -f /etc/letsencrypt/live/README ]; then
  rm /etc/letsencrypt/live/README
  print_status "info" "Removed README file from letsencrypt live directory"
fi

# Define common configuration variables
web_service='haproxy'
config_file='/etc/letsencrypt/cli.ini'
le_path='/snap/bin/'
exp_limit=5

# Tracking variables
total_checked=0
total_renewed=0
total_failed=0
total_skipped=0
total_expired=0

# Function to renew a domain certificate
renew_certificate() {
  local domain="$1"
  local cert_file="/etc/letsencrypt/live/$domain/fullchain.pem"
  local key_file="/etc/letsencrypt/live/$domain/privkey.pem"
  local combined_file="/etc/haproxy/certs/${domain}.pem"

  ((total_checked++))

  print_separator
  echo -e "${BOLD}${WHITE}Domain: ${CYAN}${domain}${NC}"
  print_separator
  echo ""

  # Check if the configuration file exists
  if [ ! -f "$config_file" ]; then
    print_status "error" "Config file does not exist: $config_file"
    echo ""
    exit 1
  fi

  # Check if the certificate file exists
  if [ ! -f "$cert_file" ]; then
    print_status "error" "Certificate file not found for domain: $domain"
    echo ""
    ((total_failed++))
    return
  fi

  # Calculate the expiration date in days
  local exp_date=$(openssl x509 -in "$cert_file" -text -noout | grep 'Not After' | cut -c 25-)
  local exp=$(date -d "$exp_date" +%s)
  local datenow=$(date -d "now" +%s)
  local days_exp=$(( (exp - datenow) / 86400 ))

  print_status "progress" "Checking expiration date..."
  
  # Display expiration info with color coding
  if [ "$days_exp" -lt 0 ]; then
    # Certificate is expired
    local abs_days=$((days_exp * -1))
    print_status "expired" "Certificate EXPIRED ${abs_days} days ago! (Expired: ${exp_date})"
    print_status "warning" "Attempting to renew expired certificate..."
    ((total_expired++))
    echo ""
  elif [ "$days_exp" -gt "$exp_limit" ]; then
    print_status "success" "Certificate is valid for ${BOLD}${days_exp}${NC}${GREEN} more days${NC}"
    print_status "info" "No renewal needed (threshold: ${exp_limit} days)"
    ((total_skipped++))
    echo ""
    return
  else
    print_status "warning" "Certificate expires in ${BOLD}${days_exp}${NC}${YELLOW} days!${NC}"
    print_status "progress" "Starting renewal process..."
    echo ""
  fi

  local logdate="certbot-$(date +%Y%m%d%H%M%S).log"
  local file_output="/tmp/$logdate"
  
  # Renew the certificate
  print_status "info" "Running certbot..."
  $le_path/certbot certonly --renew-by-default --config "$config_file" --cert-name "$domain" -d "$domain" >> "$file_output" 2>&1
  local watch_error=$(cat "$file_output" | grep "Congratulations!" | wc -l)

  if [ $watch_error -eq 1 ]; then
    echo ""
    print_status "success" "Certificate renewed successfully!"
    print_status "progress" "Creating combined certificate file..."
    cat "$cert_file" "$key_file" > "$combined_file"
    print_status "success" "Combined certificate created: $combined_file"
    
    print_status "progress" "Reloading $web_service..."
    /usr/sbin/service "$web_service" reload
    print_status "success" "Service reloaded successfully!"
    
    echo ""
    print_status "success" "Renewal process completed for: $domain"
    ((total_renewed++))
    
    # Remove the temporary log file only on success
    if [ -f "$file_output" ]; then
      rm "$file_output"
    fi
  else
    echo ""
    print_status "error" "Failed to renew certificate!"
    print_status "info" "Log file saved at: $file_output"
    echo ""
    
    # Display last 10 lines of the error log
    if [ -f "$file_output" ]; then
      echo -e "${YELLOW}Last lines from error log:${NC}"
      echo -e "${RED}────────────────────────────────────────────────────────────────${NC}"
      tail -n 10 "$file_output" | sed "s/^/${RED}│${NC} /"
      echo -e "${RED}────────────────────────────────────────────────────────────────${NC}"
      echo ""
    fi
    
    ((total_failed++))
    # Don't remove log file on error for debugging
  fi
  echo ""
}

# Count domains
domain_count=0
for domain in /etc/letsencrypt/live/*; do
  if [ -d "$domain" ]; then
    ((domain_count++))
  fi
done

if [ $domain_count -eq 0 ]; then
  print_status "warning" "No SSL certificates found in /etc/letsencrypt/live/"
  echo ""
else
  print_status "info" "Found ${BOLD}${domain_count}${NC}${WHITE} certificate(s) to check${NC}"
  echo ""
  
  # Loop through the domains and renew certificates
  for domain in /etc/letsencrypt/live/*; do
    if [ -d "$domain" ]; then
      renew_certificate "$(basename "$domain")"
    fi
  done
fi

# Final summary
print_separator
echo -e "${CYAN}${BOX_SIDE}${WHITE}${BOLD}                    Process Complete!${NC}                       ${CYAN}${BOX_SIDE}${NC}"
print_separator
echo ""

# Display statistics
echo -e "${BOLD}${WHITE}Summary:${NC}"
echo -e "  ${BLUE}ℹ${NC}  Total certificates checked: ${BOLD}${total_checked}${NC}"
echo -e "  ${GREEN}✓${NC}  Successfully renewed: ${BOLD}${GREEN}${total_renewed}${NC}"
echo -e "  ${BLUE}➜${NC}  Skipped (valid): ${BOLD}${total_skipped}${NC}"
echo -e "  ${RED}✗${NC}  Failed to renew: ${BOLD}${RED}${total_failed}${NC}"
if [ $total_expired -gt 0 ]; then
  echo -e "  ${RED}⏱${NC}  Expired certificates: ${BOLD}${RED}${total_expired}${NC}"
fi
echo ""

# Suggestions for cleanup
if [ $total_failed -gt 0 ]; then
  echo -e "${YELLOW}Suggestions:${NC}"
  echo -e "  ${YELLOW}•${NC} Check error logs in /tmp/ for details"
  echo -e "  ${YELLOW}•${NC} Ensure port 80/443 is accessible for HTTP-01 challenge"
  echo -e "  ${YELLOW}•${NC} Consider deleting expired certificates: ${CYAN}certbot delete --cert-name <domain>${NC}"
  echo ""
fi

print_separator
echo ""
