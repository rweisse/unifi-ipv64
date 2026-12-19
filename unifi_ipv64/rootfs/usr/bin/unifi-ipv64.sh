#!/command/with-contenv bashio
# shellcheck shell=bash
# ==============================================================================
# UniFI-IPv64
#
# Reads the public IPv4 and IPv6 address from a UniFi router and updates the
# matching ipv64.net DynDNS records when an address has changed.
# ==============================================================================
set -u

readonly STATE_FILE="/data/state.json"
readonly UNIFI_API_PATH="/proxy/network/v2/api/site/default/aggregated-dashboard?historySeconds=0"
readonly IPV64_UPDATE_URL="https://ipv64.net/nic/update"

# Options
unifi_hostname=""
unifi_verify_ssl="false"
unifi_key=""
ipv64_subdomain=""
ipv64_key=""
ipv4_enabled="false"
ipv6_enabled="false"
interval_minutes="5"
interval_seconds="300"

# Addresses of the current run
current_ipv4=""
current_ipv6=""

# Addresses of the previous run (the "cached" values from the task)
cached_ipv4=""
cached_ipv6=""

# PID of the background sleep, needed for a fast shutdown
sleep_pid=""

# ------------------------------------------------------------------------------
# Log a fatal message and exit with an error
# ------------------------------------------------------------------------------
fail() {
    bashio::log.fatal "${1}"
    exit 1
}

# ------------------------------------------------------------------------------
# Remove leading and trailing whitespace
# ------------------------------------------------------------------------------
trim() {
    local value="${1:-}"

    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "${value}"
}

# ------------------------------------------------------------------------------
# Check if a string is a valid IPv4 address
# ------------------------------------------------------------------------------
is_ipv4_address() {
    local address="${1:-}"
    local octet
    local IFS='.'

    [[ "${address}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1

    # shellcheck disable=SC2086
    for octet in ${address}; do
        (( 10#${octet} <= 255 )) || return 1
    done

    return 0
}

# ------------------------------------------------------------------------------
# Check if a string is a valid IPv6 address
# ------------------------------------------------------------------------------
is_ipv6_address() {
    local address="${1:-}"

    [[ "${address}" == *:* ]] || return 1
    [[ "${address}" =~ ^[0-9a-fA-F:]+$ ]] || return 1
    (( ${#address} <= 45 )) || return 1

    return 0
}

# ------------------------------------------------------------------------------
# Normalize an address reported by the UniFi router
# ------------------------------------------------------------------------------
normalize_ip() {
    local address

    address=$(trim "${1:-}")
    address="${address%%/*}"  # strip a prefix length, e.g. /64 or /128
    address="${address#[}"
    address="${address%]}"

    printf '%s' "${address}"
}

# ------------------------------------------------------------------------------
# Extract the first public IPv4 address from the UniFi dashboard response
# ------------------------------------------------------------------------------
extract_ipv4() {
    jq -r '
        [ .system_status.wan_groups[]?
          | select(.wan_group == "WAN")
          | .ip // empty
        ]
        | map(select(. != null and . != ""))
        | first // empty
    ' 2>/dev/null || true
}

# ------------------------------------------------------------------------------
# Extract the first public IPv6 address from the UniFi dashboard response
# ------------------------------------------------------------------------------
extract_ipv6() {
    jq -r '
        [ .system_status.wan_groups[]?
          | select(.wan_group == "WAN")
          | .ipv6
          | if type == "array" then .[] elif type == "string" then . else empty end
        ]
        | map(select(. != null and . != ""))
        | first // empty
    ' 2>/dev/null || true
}

# ------------------------------------------------------------------------------
# Read and validate the app options
# ------------------------------------------------------------------------------
load_options() {
    unifi_hostname=$(bashio::config 'UNIFI_HOSTNAME')
    unifi_key=$(bashio::config 'UNIFI_KEY')
    ipv64_subdomain=$(bashio::config 'IPv64_SUBDOMAIN')
    ipv64_key=$(bashio::config 'IPv64_KEY')
    interval_minutes=$(bashio::config 'INTERVAL')

    if bashio::config.true 'IPv4_ENABLED'; then
        ipv4_enabled="true"
    else
        ipv4_enabled="false"
    fi

    if bashio::config.true 'IPv6_ENABLED'; then
        ipv6_enabled="true"
    else
        ipv6_enabled="false"
    fi

    if bashio::config.true 'UNIFI_VERIFY_SSL'; then
        unifi_verify_ssl="true"
    else
        unifi_verify_ssl="false"
    fi

    # Normalize the router address, a scheme or trailing slash is a common
    # copy/paste mistake
    unifi_hostname=$(trim "${unifi_hostname}")
    unifi_hostname="${unifi_hostname#http://}"
    unifi_hostname="${unifi_hostname#https://}"
    unifi_hostname="${unifi_hostname%/}"

    # Normalize the ipv64 subdomain: it is the label in front of .IPV64.NET
    ipv64_subdomain=$(trim "${ipv64_subdomain}")
    ipv64_subdomain="${ipv64_subdomain,,}"
    ipv64_subdomain="${ipv64_subdomain%.}"
    if [[ "${ipv64_subdomain}" == *.ipv64.net ]]; then
        ipv64_subdomain="${ipv64_subdomain%.ipv64.net}"
    fi

    if [[ -z "${unifi_hostname}" ]]; then
        fail "The option UNIFI_HOSTNAME must not be empty."
    fi
    if [[ -z "${unifi_key}" ]]; then
        fail "The option UNIFI_KEY must not be empty."
    fi
    if [[ -z "${ipv64_subdomain}" ]]; then
        fail "The option IPv64_SUBDOMAIN must not be empty."
    fi
    if [[ -z "${ipv64_key}" ]]; then
        fail "The option IPv64_KEY must not be empty."
    fi
    if ! [[ "${interval_minutes}" =~ ^[0-9]+$ ]] \
        || (( 10#${interval_minutes} < 1 )); then
        fail "The option INTERVAL must be a positive number of minutes."
    fi

    if [[ "${ipv4_enabled}" == "false" && "${ipv6_enabled}" == "false" ]]; then
        fail "Both IPv4_ENABLED and IPv6_ENABLED are disabled, there is nothing to update."
    fi

    interval_seconds=$(( 10#${interval_minutes} * 60 ))
}

# ------------------------------------------------------------------------------
# Load the cached addresses of the previous run
# ------------------------------------------------------------------------------
load_state() {
    [[ -f "${STATE_FILE}" ]] || return 0

    cached_ipv4=$(jq -r '.ipv4 // ""' "${STATE_FILE}" 2>/dev/null || true)
    cached_ipv6=$(jq -r '.ipv6 // ""' "${STATE_FILE}" 2>/dev/null || true)

    # Never trust a state file that was edited or truncated
    if ! is_ipv4_address "${cached_ipv4}"; then
        cached_ipv4=""
    fi
    if ! is_ipv6_address "${cached_ipv6}"; then
        cached_ipv6=""
    fi

    bashio::log.debug \
        "Loaded cached addresses: IPv4=${cached_ipv4:-<none>}, IPv6=${cached_ipv6:-<none>}"
}

# ------------------------------------------------------------------------------
# Persist the cached addresses, so they survive a restart of the app
# ------------------------------------------------------------------------------
save_state() {
    local tmp_file="${STATE_FILE}.tmp"

    if ! jq -n \
        --arg ipv4 "${cached_ipv4}" \
        --arg ipv6 "${cached_ipv6}" \
        '{ipv4: $ipv4, ipv6: $ipv6}' > "${tmp_file}"; then
        bashio::log.error "Unable to write the state file ${STATE_FILE}."
        rm -f "${tmp_file}"
        return 1
    fi

    if ! mv -f "${tmp_file}" "${STATE_FILE}"; then
        bashio::log.error "Unable to replace the state file ${STATE_FILE}."
        rm -f "${tmp_file}"
        return 1
    fi

    return 0
}

# ------------------------------------------------------------------------------
# Query the UniFi router and fill current_ipv4 / current_ipv6
# ------------------------------------------------------------------------------
fetch_unifi_addresses() {
    local url
    local response
    local -a curl_options=(
        --silent
        --show-error
        --fail
        --location
        --max-time 20
        --header "X-API-Key: ${unifi_key}"
        --header "Accept: application/json"
    )

    # UniFi routers usually use a self-signed certificate
    if [[ "${unifi_verify_ssl}" != "true" ]]; then
        curl_options+=(--insecure)
    fi

    url="https://${unifi_hostname}${UNIFI_API_PATH}"
    bashio::log.debug "Querying the UniFi router: ${url}"

    if ! response=$(curl "${curl_options[@]}" "${url}"); then
        bashio::log.error \
            "Unable to query the UniFi router at ${unifi_hostname}."
        bashio::log.error \
            "Check UNIFI_HOSTNAME, UNIFI_KEY and the network connectivity."
        return 1
    fi

    if ! jq -e '.system_status.wan_groups' > /dev/null 2>&1 <<< "${response}"; then
        bashio::log.error \
            "The UniFi router returned an unexpected response (no WAN status)."
        return 1
    fi

    current_ipv4=$(normalize_ip "$(extract_ipv4 <<< "${response}")")
    current_ipv6=$(normalize_ip "$(extract_ipv6 <<< "${response}")")

    if [[ "${ipv4_enabled}" == "true" ]] && ! is_ipv4_address "${current_ipv4}"; then
        bashio::log.warning \
            "The UniFi router did not report a valid public IPv4 address."
        current_ipv4=""
    fi

    if [[ "${ipv6_enabled}" == "true" ]] && ! is_ipv6_address "${current_ipv6}"; then
        bashio::log.warning \
            "The UniFi router did not report a valid public IPv6 address."
        current_ipv6=""
    fi

    return 0
}

# ------------------------------------------------------------------------------
# Send the update request to ipv64.net
# ------------------------------------------------------------------------------
update_ipv64() {
    local domain="${ipv64_subdomain}.IPV64.NET"
    local send_ipv4="${1}"
    local send_ipv6="${2}"
    local response
    local status
    local -a curl_options=(
        --get
        --silent
        --show-error
        --fail
        --location
        --max-time 30
        --data-urlencode "key=${ipv64_key}"
        --data-urlencode "domain=${domain}"
    )

    if [[ "${send_ipv4}" == "true" ]]; then
        curl_options+=(--data-urlencode "ip=${current_ipv4}")
    fi
    if [[ "${send_ipv6}" == "true" ]]; then
        curl_options+=(--data-urlencode "ip6=${current_ipv6}")
    fi

    bashio::log.info \
        "Updating ${domain} on ipv64.net (IPv4: ${send_ipv4}, IPv6: ${send_ipv6})"

    if ! response=$(curl "${curl_options[@]}" "${IPV64_UPDATE_URL}"); then
        bashio::log.error \
            "The ipv64.net update request failed."
        bashio::log.error \
            "Check IPv64_SUBDOMAIN, IPv64_KEY and the rate limits of ipv64.net."
        return 1
    fi

    status=$(jq -r '
        [ .status, .Status ]
        | map(select(. != null and . != ""))
        | first // empty
    ' <<< "${response}" 2>/dev/null || true)

    if [[ -n "${status}" ]]; then
        bashio::log.info "ipv64.net status: ${status}"
    else
        bashio::log.info "ipv64.net response: ${response:0:300}"
    fi

    # Only remember the addresses that ipv64.net accepted
    if [[ "${send_ipv4}" == "true" ]]; then
        cached_ipv4="${current_ipv4}"
    fi
    if [[ "${send_ipv6}" == "true" ]]; then
        cached_ipv6="${current_ipv6}"
    fi

    if ! save_state; then
        bashio::log.warning \
            "The addresses could not be cached, the update may be repeated."
    fi

    return 0
}

# ------------------------------------------------------------------------------
# Run a single synchronization cycle
# ------------------------------------------------------------------------------
sync_once() {
    local v4_changed="false"
    local v6_changed="false"
    local send_ipv4="false"
    local send_ipv6="false"

    if ! fetch_unifi_addresses; then
        return 1
    fi

    if [[ "${ipv4_enabled}" == "true" && -n "${current_ipv4}" \
        && "${current_ipv4}" != "${cached_ipv4}" ]]; then
        v4_changed="true"
        bashio::log.info \
            "Public IPv4 address changed: ${cached_ipv4:-<none>} -> ${current_ipv4}"
    fi

    if [[ "${ipv6_enabled}" == "true" && -n "${current_ipv6}" \
        && "${current_ipv6}" != "${cached_ipv6}" ]]; then
        v6_changed="true"
        bashio::log.info \
            "Public IPv6 address changed: ${cached_ipv6:-<none>} -> ${current_ipv6}"
    fi

    if [[ "${v4_changed}" == "false" && "${v6_changed}" == "false" ]]; then
        bashio::log.info \
            "No address change detected, ipv64.net update skipped."
        return 0
    fi

    # Pick the update variant that matches the enabled address families
    if [[ "${ipv4_enabled}" == "true" && -n "${current_ipv4}" \
        && "${ipv6_enabled}" == "true" && -n "${current_ipv6}" ]]; then
        send_ipv4="true"
        send_ipv6="true"
    elif [[ "${ipv4_enabled}" == "true" && -n "${current_ipv4}" ]]; then
        send_ipv4="true"
        if [[ "${ipv6_enabled}" == "true" ]]; then
            bashio::log.warning \
                "IPv6 is enabled but unavailable, updating IPv4 only."
        fi
    elif [[ "${ipv6_enabled}" == "true" && -n "${current_ipv6}" ]]; then
        send_ipv6="true"
        if [[ "${ipv4_enabled}" == "true" ]]; then
            bashio::log.warning \
                "IPv4 is enabled but unavailable, updating IPv6 only."
        fi
    else
        bashio::log.error \
            "An address changed, but no usable address was reported by the router."
        return 1
    fi

    update_ipv64 "${send_ipv4}" "${send_ipv6}"
}

# ------------------------------------------------------------------------------
# Stop the app cleanly on SIGTERM / SIGINT
# ------------------------------------------------------------------------------
shutdown() {
    bashio::log.info "Received a termination signal, stopping UniFI-IPv64."

    if [[ -n "${sleep_pid}" ]]; then
        kill "${sleep_pid}" 2>/dev/null || true
    fi

    exit 0
}

# ------------------------------------------------------------------------------
# Main entry point
# ------------------------------------------------------------------------------
main() {
    if bashio::config.has_value 'log_level'; then
        bashio::log.level "$(bashio::config 'log_level')"
    fi

    load_options
    load_state

    bashio::log.info "Starting UniFI-IPv64"
    bashio::log.info \
        "UniFi router: https://${unifi_hostname} (TLS verification: ${unifi_verify_ssl})"
    bashio::log.info "ipv64.net domain: ${ipv64_subdomain}.IPV64.NET"
    bashio::log.info \
        "IPv4 updates: ${ipv4_enabled}, IPv6 updates: ${ipv6_enabled}, interval: ${interval_minutes} minute(s)"

    trap shutdown TERM INT

    while true; do
        if ! sync_once; then
            bashio::log.warning \
                "Synchronization failed, retrying in ${interval_minutes} minute(s)."
        fi

        sleep "${interval_seconds}" &
        sleep_pid=$!
        wait "${sleep_pid}" || true
        sleep_pid=""
    done
}

main "$@"
