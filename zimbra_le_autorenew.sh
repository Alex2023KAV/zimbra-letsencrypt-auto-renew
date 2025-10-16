#!/bin/bash
set -euo pipefail

CERTBOT=""
CONFIG_FILE="/etc/zimbra_ssl/config.env"
LOCK_FILE="/var/lock/zimbra_le_autorenew.lock"
LOG_FILE="/var/log/zimbra_ssl_renew.log"
LOG_MAX_SIZE=$((10 * 1024 * 1024))

DOMAIN="${DOMAIN:-mail.omigroup.com.ua}"
LIVE_DIR="${LIVE_DIR:-/etc/letsencrypt/live}"
ZLE_DIR="${ZLE_DIR:-/opt/zimbra/ssl/letsencrypt}"
COMM_DIR="${COMM_DIR:-/opt/zimbra/ssl/zimbra/commercial}"
MIN_FREE_SPACE_GB="${MIN_FREE_SPACE_GB:-1}"
USE_RESTART="${USE_RESTART:-false}"
TG_TOKEN="${TG_TOKEN:-}"
TG_CHAT="${TG_CHAT:-}"

ts() {
    date +"%Y-%m-%d %H:%M:%S"
}

log() {
    local msg
    msg="$(ts) $1"
    echo "$msg" | tee -a "$LOG_FILE"
}

rotate_log() {
    if [[ -f "$LOG_FILE" ]]; then
        local size
        size=$(stat -c %s "$LOG_FILE" 2>/dev/null || stat -f %z "$LOG_FILE" 2>/dev/null || echo 0)
        if [[ $size -gt $LOG_MAX_SIZE ]]; then
            mv "$LOG_FILE" "${LOG_FILE}.$(date +%Y%m%d-%H%M%S)"
            log "Log rotated"
            find "$(dirname "$LOG_FILE")" -name "$(basename "$LOG_FILE").*" -mtime +30 -delete 2>/dev/null || true
        fi
    fi
}

notify() {
    local msg="$1"
    [[ -z "$TG_TOKEN" || -z "$TG_CHAT" ]] && return 0
    [[ "$TG_TOKEN" == "YOUR_BOT_TOKEN_HERE" ]] && return 0
    command -v curl >/dev/null 2>&1 || return 0
    curl -s -X POST "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" -d chat_id="${TG_CHAT}" -d parse_mode="HTML" --data-urlencode "text=${msg}" >/dev/null 2>&1 || true
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        log "Root required"
        exit 1
    fi
}

load_config() {
    if [[ -f "$CONFIG_FILE" ]]; then
        source "$CONFIG_FILE"
        log "Config loaded from $CONFIG_FILE"
    else
        log "Config not found, using defaults"
    fi
}

require_deps() {
    local missing=()
    for cmd in openssl curl; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done
    if ! CERTBOT=$(command -v certbot 2>/dev/null); then
        if [[ -x /snap/bin/certbot ]]; then
            CERTBOT="/snap/bin/certbot"
        else
            missing+=("certbot")
        fi
    fi
    if [[ ${#missing[@]} -gt 0 ]]; then
        log "Missing dependencies: ${missing[*]}"
        notify "Zimbra SSL: missing dependencies: ${missing[*]}"
        exit 1
    fi
    log "All dependencies found (certbot: $CERTBOT)"
}

check_zimbra_status() {
    log "Checking Zimbra status..."
    local status_output
    status_output=$(su - zimbra -c "zmcontrol status" 2>&1) || true
    local critical_services=("mailbox" "mta" "proxy")
    local all_running=true
    for service in "${critical_services[@]}"; do
        if echo "$status_output" | grep -q "${service}.*Running"; then
            log "Service $service: OK"
        else
            log "ERROR: Service $service not running"
            all_running=false
        fi
    done
    if [[ "$all_running" == "false" ]]; then
        notify "Zimbra SSL: critical services not running"
        exit 1
    fi
    log "All critical services running"
}

check_free_space() {
    local path="$1"
    local min_gb="$2"
    local min_kb=$((min_gb * 1048576))
    if [[ ! -d "$path" ]]; then
        log "Path $path does not exist, skipping space check"
        return 0
    fi
    local free_kb
    free_kb=$(df --output=avail "$path" 2>/dev/null | tail -1)
    if [[ ${free_kb:-0} -lt $min_kb ]]; then
        log "Low space on $path (free: $((free_kb / 1024)) MB, required: $((min_gb * 1024)) MB)"
        notify "Zimbra SSL: low disk space on $path"
        exit 1
    fi
    log "Space check OK: $path (free: $((free_kb / 1024)) MB)"
}

deploy() {
    log "=========================================="
    log "=== Certificate Deployment Started ==="
    log "=========================================="
    require_deps
    check_zimbra_status
    check_free_space "/" "$MIN_FREE_SPACE_GB"
    check_free_space "/opt/zimbra" "$MIN_FREE_SPACE_GB"
    local live_path="${LIVE_DIR}/${DOMAIN}"
    log "Certificate path: $live_path"
    local required_files=("privkey.pem" "cert.pem")
    for file in "${required_files[@]}"; do
        if [[ ! -f "${live_path}/${file}" ]]; then
            log "ERROR: Missing file ${live_path}/${file}"
            notify "Zimbra SSL: missing certificate file ${file}"
            exit 1
        fi
        log "Found: ${file}"
    done
    log "Creating directories..."
    mkdir -p "${ZLE_DIR}" "${COMM_DIR}"
    log "Copying certificates to ${ZLE_DIR}..."
    cp -f "${live_path}/privkey.pem" "${ZLE_DIR}/privkey.pem"
    cp -f "${live_path}/cert.pem" "${ZLE_DIR}/cert.pem"
    log "Building certificate chain for Zimbra..."
    if [[ -f "${live_path}/fullchain.pem" ]]; then
        awk 'BEGIN {cert_count=0} /-----BEGIN CERTIFICATE-----/ {cert_count++} cert_count > 1 {print}' "${live_path}/fullchain.pem" > "${ZLE_DIR}/chain.pem"
        if [[ -s "${ZLE_DIR}/chain.pem" ]]; then
            log "Certificate chain extracted from fullchain.pem"
            cp -f "${live_path}/fullchain.pem" "${ZLE_DIR}/fullchain.pem"
        else
            log "WARNING: Failed to extract chain, using chain.pem as-is"
            if [[ -f "${live_path}/chain.pem" ]]; then
                cp -f "${live_path}/chain.pem" "${ZLE_DIR}/chain.pem"
            else
                log "ERROR: No chain file available"
                exit 1
            fi
        fi
    elif [[ -f "${live_path}/chain.pem" ]]; then
        cp -f "${live_path}/chain.pem" "${ZLE_DIR}/chain.pem"
        log "Using chain.pem (fullchain.pem not found)"
    else
        log "ERROR: No chain or fullchain file found"
        notify "Zimbra SSL: certificate chain file missing"
        exit 1
    fi
    if [[ ! -s "${ZLE_DIR}/chain.pem" ]]; then
        log "ERROR: chain.pem is empty"
        notify "Zimbra SSL: chain.pem is empty"
        exit 1
    fi
    log "Setting ownership to zimbra:zimbra..."
    chown zimbra:zimbra "${ZLE_DIR}"/*.pem 2>/dev/null || true
    chown zimbra:zimbra "${COMM_DIR}" 2>/dev/null || true
    log "Verifying certificate with zmcertmgr..."
    if ! su - zimbra -c "/opt/zimbra/bin/zmcertmgr verifycrt comm ${ZLE_DIR}/privkey.pem ${ZLE_DIR}/cert.pem ${ZLE_DIR}/chain.pem" 2>&1 | tee -a "$LOG_FILE"; then
        log "ERROR: Certificate verification failed"
        log "Attempting to download Let's Encrypt root certificate..."
        if curl -s https://letsencrypt.org/certs/isrgrootx1.pem -o /tmp/isrgrootx1.pem 2>/dev/null; then
            cat "${ZLE_DIR}/chain.pem" /tmp/isrgrootx1.pem > "${ZLE_DIR}/chain_with_root.pem"
            mv "${ZLE_DIR}/chain_with_root.pem" "${ZLE_DIR}/chain.pem"
            log "Added ISRG Root X1 to chain, retrying verification..."
            if ! su - zimbra -c "/opt/zimbra/bin/zmcertmgr verifycrt comm ${ZLE_DIR}/privkey.pem ${ZLE_DIR}/cert.pem ${ZLE_DIR}/chain.pem" 2>&1 | tee -a "$LOG_FILE"; then
                log "ERROR: Certificate verification still failed after adding root CA"
                notify "Zimbra SSL: certificate verification failed"
                exit 1
            fi
            log "Certificate verification: PASSED (after adding root CA)"
        else
            log "ERROR: Could not download root certificate"
            notify "Zimbra SSL: certificate verification failed"
            exit 1
        fi
    else
        log "Certificate verification: PASSED"
    fi
    log "Deploying certificate with zmcertmgr..."
    su - zimbra -c "cp -f ${ZLE_DIR}/privkey.pem ${COMM_DIR}/commercial.key"
    if ! su - zimbra -c "/opt/zimbra/bin/zmcertmgr deploycrt comm ${ZLE_DIR}/cert.pem ${ZLE_DIR}/chain.pem" 2>&1 | tee -a "$LOG_FILE"; then
        log "ERROR: Certificate deployment failed"
        notify "Zimbra SSL: certificate deployment failed"
        exit 1
    fi
    log "Certificate deployed successfully"
    local use_restart_lower
    if [[ ${BASH_VERSINFO[0]:-3} -ge 4 ]]; then
        use_restart_lower="${USE_RESTART,,}"
    else
        use_restart_lower=$(echo "$USE_RESTART" | tr '[:upper:]' '[:lower:]')
    fi
    if [[ "$use_restart_lower" =~ ^(true|yes|1)$ ]]; then
        log "Restarting Zimbra services (full restart)..."
        su - zimbra -c "zmproxyctl restart" 2>&1 | tee -a "$LOG_FILE" || log "WARNING: zmproxy restart had issues"
        su - zimbra -c "zmmailboxdctl restart" 2>&1 | tee -a "$LOG_FILE" || log "WARNING: mailbox restart had issues"
    else
        log "Reloading Zimbra services (graceful reload)..."
        if su - zimbra -c "zmproxyctl reload" 2>&1 | tee -a "$LOG_FILE"; then
            log "zmproxy reloaded successfully"
        else
            log "Reload not supported, restarting zmproxy..."
            su - zimbra -c "zmproxyctl restart" 2>&1 | tee -a "$LOG_FILE"
        fi
        if su - zimbra -c "zmmailboxdctl reload" 2>&1 | tee -a "$LOG_FILE"; then
            log "mailbox reloaded successfully"
        else
            log "Reload not supported, restarting mailbox..."
            su - zimbra -c "zmmailboxdctl restart" 2>&1 | tee -a "$LOG_FILE"
        fi
    fi
    local exp nb
    exp=$(openssl x509 -in "${live_path}/cert.pem" -noout -enddate 2>/dev/null | cut -d= -f2 || echo "unknown")
    nb=$(openssl x509 -in "${live_path}/cert.pem" -noout -startdate 2>/dev/null | cut -d= -f2 || echo "unknown")
    log "=========================================="
    log "=== DEPLOYMENT SUCCESSFUL ==="
    log "Domain: ${DOMAIN}"
    log "Valid from: ${nb}"
    log "Expires: ${exp}"
    log "=========================================="
    notify "<b>✅ Zimbra SSL Certificate Updated</b>

Domain: <code>${DOMAIN}</code>
Valid from: <code>${nb}</code>
Expires: <code>${exp}</code>"
    rotate_log
}

renew_certificates() {
    log "=========================================="
    log "=== Certificate Renewal Started ==="
    log "=========================================="
    require_deps
    log "Running certbot renew for ${DOMAIN}..."
    if $CERTBOT renew --standalone --quiet --pre-hook "su - zimbra -c 'zmproxyctl stop' || true" --post-hook "su - zimbra -c 'zmproxyctl start' || true" --deploy-hook "$0 deploy" 2>&1 | tee -a "$LOG_FILE"; then
        log "Certbot renew completed successfully"
    else
        log "ERROR: Certbot renew failed"
        notify "❌ Zimbra SSL: certbot renew failed"
        exit 1
    fi
    log "Renewal check completed"
    rotate_log
}

main() {
    mkdir -p "$(dirname "$LOCK_FILE")" "$(dirname "$LOG_FILE")"
    exec 9>"$LOCK_FILE"
    if ! flock -n 9; then
        echo "$(date '+%F %T') Script already running, exiting" >> "$LOG_FILE"
        exit 0
    fi
    check_root
    load_config
    case "${1:-}" in
        deploy)
            deploy
            ;;
        renew|"")
            renew_certificates
            ;;
        *)
            echo "Usage: $0 [deploy|renew]"
            echo "  deploy - Deploy existing certificate to Zimbra"
            echo "  renew  - Run certbot renewal check (default)"
            exit 1
            ;;
    esac
}

main "$@"
