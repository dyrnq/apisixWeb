#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# apisixWeb E2E - shared configuration, HTTP helpers and assertions.
#
# This file is sourced by run-e2e.sh and by every script under cases/.
# It only defines variables and functions, it never runs anything by itself.
# ---------------------------------------------------------------------------

# --- what we talk to -------------------------------------------------------
APISIXWEB_PORT="${APISIXWEB_PORT:-28080}"
APISIXWEB_URL="${APISIXWEB_URL:-http://127.0.0.1:${APISIXWEB_PORT}}"
APISIX_ADMIN_ROOT="${APISIX_ADMIN_ROOT:-http://127.0.0.1:9180}"
APISIX_ADMIN_URL="${APISIX_ADMIN_URL:-${APISIX_ADMIN_ROOT}/apisix/admin}"
APISIX_PROXY_URL="${APISIX_PROXY_URL:-http://127.0.0.1:9080}"
APISIX_API_KEY="${APISIX_API_KEY:-edd1c9f034335f136f87ad84b625c8f1}"

# --- credentials of the seeded admin account --------------------------------
E2E_USER="${E2E_USER:-admin}"
E2E_PASS="${E2E_PASS:-admin}"
E2E_INSTID="${E2E_INSTID:-1}"

# --- session state ----------------------------------------------------------
E2E_TOKEN="${E2E_TOKEN:-}"
E2E_HTTP_STATUS=""
E2E_HTTP_BODY=""

# --- counters ---------------------------------------------------------------
E2E_ASSERT_OK=0
E2E_ASSERT_FAIL=0
E2E_CASE_NAME="${E2E_CASE_NAME:-$(basename "${BASH_SOURCE[1]:-e2e}" .sh)}"

# --- misc -------------------------------------------------------------------
E2E_TMP_DIR="${E2E_TMP_DIR:-/tmp/apisixweb-e2e}"
E2E_LOG_DIR="${E2E_LOG_DIR:-${E2E_TMP_DIR}/logs}"

# the port of the tcp echo server of the stack, the upstream of the stream
# route case
E2E_ECHO_PORT="${E2E_ECHO_PORT:-19992}"

# --- the project ------------------------------------------------------------
E2E_SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
E2E_PROJECT_DIR=$(cd "${E2E_SCRIPT_DIR}/../.." > /dev/null 2>&1 && pwd -P)

# apisixWeb decodes jwt.secret as base64 before it turns it into a signing
# key, so the value has to be a base64 string of at least 32 bytes
E2E_JWT_SECRET="${E2E_JWT_SECRET:-$(printf '%s' 'apisixWeb-e2e-0123456789abcdefghijklmnopqrstuvwxyz-0123456789AB' | base64 | tr -d '\n')}"

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    E2E_C_GREEN=$'\033[32m'
    E2E_C_RED=$'\033[31m'
    E2E_C_YELLOW=$'\033[33m'
    E2E_C_RESET=$'\033[0m'
else
    E2E_C_GREEN=""
    E2E_C_RED=""
    E2E_C_YELLOW=""
    E2E_C_RESET=""
fi


# ---------------------------------------------------------------------------
# output helpers
# ---------------------------------------------------------------------------

fun_echo_info() {
    echo "${E2E_C_YELLOW}==>${E2E_C_RESET} $*"
}

fun_echo_step() {
    echo "${E2E_C_GREEN}  ->${E2E_C_RESET} $*"
}

fun_echo_warn() {
    echo "${E2E_C_YELLOW}WARN${E2E_C_RESET} $*"
}

fun_echo_error() {
    echo "${E2E_C_RED}ERR${E2E_C_RESET} $*" >&2
}


# ---------------------------------------------------------------------------
# assertions
#
# Every assertion prints one line and bumps a counter. They always return 0 so
# that a failing expectation does not abort the case under `set -e`; the case
# keeps running and reports every problem it found.
# ---------------------------------------------------------------------------

fun_assert_ok() {
    E2E_ASSERT_OK=$((E2E_ASSERT_OK + 1))
    echo "${E2E_C_GREEN}[PASS]${E2E_C_RESET} $*"
}

fun_assert_fail() {
    E2E_ASSERT_FAIL=$((E2E_ASSERT_FAIL + 1))
    echo "${E2E_C_RED}[FAIL]${E2E_C_RESET} $*"
}

# fun_assert_eq <expected> <actual> <message>
fun_assert_eq() {
    local expected="$1" actual="$2" message="$3"
    if [ "$expected" = "$actual" ]; then
        fun_assert_ok "$message"
    else
        fun_assert_fail "$message (expected: '${expected}', actual: '${actual}')"
    fi
}

# fun_assert_ne <not_expected> <actual> <message>
fun_assert_ne() {
    local unexpected="$1" actual="$2" message="$3"
    if [ "$unexpected" != "$actual" ]; then
        fun_assert_ok "$message"
    else
        fun_assert_fail "$message (value must not be: '${unexpected}')"
    fi
}

# fun_assert_gt <actual> <lower_bound> <message> - numeric comparison
fun_assert_gt() {
    local actual="$1" bound="$2" message="$3"
    if [ -n "${actual}" ] && [ "${actual}" -gt "${bound}" ] 2>/dev/null; then
        fun_assert_ok "$message"
    else
        fun_assert_fail "$message (expected a value above: '${bound}', actual: '${actual}')"
    fi
}

# fun_assert_contains <haystack> <needle> <message>
fun_assert_contains() {
    local haystack="$1" needle="$2" message="$3"
    case "$haystack" in
        *"$needle"*) fun_assert_ok "$message" ;;
        *) fun_assert_fail "$message (does not contain: '${needle}')" ;;
    esac
}

# fun_assert_not_contains <haystack> <needle> <message>
fun_assert_not_contains() {
    local haystack="$1" needle="$2" message="$3"
    case "$haystack" in
        *"$needle"*) fun_assert_fail "$message (unexpectedly contains: '${needle}')" ;;
        *) fun_assert_ok "$message" ;;
    esac
}

# fun_assert_json <json> <jq-filter> <expected> <message>
fun_assert_json() {
    local json="$1" filter="$2" expected="$3" message="$4"
    local actual
    actual=$(printf '%s' "$json" | jq -r "$filter" 2>/dev/null || echo "<jq-error>")
    fun_assert_eq "$expected" "$actual" "$message"
}

# fun_assert_json_contains <json> <jq-filter> <needle> <message>
fun_assert_json_contains() {
    local json="$1" filter="$2" needle="$3" message="$4"
    local actual
    actual=$(printf '%s' "$json" | jq -r "$filter" 2>/dev/null || echo "<jq-error>")
    fun_assert_contains "$actual" "$needle" "$message"
}

# fun_assert_head_contains <needle> <message> - the headers of the last answer
#
# The name of a header is written in a different case by every server, so both
# sides are put into lower case before they are compared.
fun_assert_head_contains() {
    local needle="$1" message="$2"
    local head
    head=$(printf '%s' "${E2E_HTTP_HEAD}" | tr '[:upper:]' '[:lower:]')
    fun_assert_contains "${head}" "$(printf '%s' "${needle}" | tr '[:upper:]' '[:lower:]')" "${message}"
}

fun_assert_summary() {
    echo
    if [ "$E2E_ASSERT_FAIL" -eq 0 ]; then
        echo "${E2E_C_GREEN}[${E2E_CASE_NAME}] all ${E2E_ASSERT_OK} assertions passed${E2E_C_RESET}"
        return 0
    fi
    echo "${E2E_C_RED}[${E2E_CASE_NAME}] ${E2E_ASSERT_FAIL} of $((E2E_ASSERT_OK + E2E_ASSERT_FAIL)) assertions failed${E2E_C_RESET}"
    return 1
}


# fun_trim_end <text> - the text without the whitespace at the end of it
#
# The shell and the json tools do not agree about the whitespace at the end
# of a value, a comparison of two texts has to cut it off on both sides
# first.
fun_trim_end() {
    printf '%s' "$1" | sed -e 's/[[:space:]]*$//'
}


# ---------------------------------------------------------------------------
# ports
# ---------------------------------------------------------------------------

# fun_port_in_use <port> - is something listening on the port
#
# The connection is opened in a subshell, so no file descriptor is left behind
# in the caller.
fun_port_in_use() {
    local port="$1"
    (exec 3<>"/dev/tcp/127.0.0.1/${port}") 2>/dev/null
}

# fun_wait_port_free <port> [timeout_seconds]
#
# A container that is going away keeps its ports for a moment, starting the
# next one too early ends in "Address already in use" - and apisix then loops
# forever, because the socket file of the crashed attempt is still there.
fun_wait_port_free() {
    local port="$1" timeout="${2:-30}" waited=0
    while [ "${waited}" -lt "${timeout}" ]; do
        if ! fun_port_in_use "${port}"; then return 0; fi
        sleep 1; waited=$((waited + 1))
    done
    fun_echo_warn "port ${port} is still in use after ${timeout}s"
    return 1
}


# fun_dump_container_log <container> <file> - the log of a container
#
# A container that is already gone has no log any more, the file of an
# earlier dump is kept in that case.
fun_dump_container_log() {
    local name="$1" file="$2"

    if ! docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "${name}"; then
        return 0
    fi

    docker logs "${name}" > "${file}" 2>&1 || true
}


# ---------------------------------------------------------------------------
# http helpers
# ---------------------------------------------------------------------------

# fun_b64x2 <plaintext> - the login form expects base64(base64(plaintext))
fun_b64x2() {
    printf '%s' "$1" | base64 | tr -d '\n' | base64 | tr -d '\n'
}

# fun_wait_http <url> [timeout_seconds] - poll until the url answers 2xx/3xx
fun_wait_http() {
    local url="$1" timeout="${2:-60}" waited=0 code=""
    while [ "$waited" -lt "$timeout" ]; do
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$url" 2>/dev/null || true)
        if [ -n "$code" ] && [ "$code" != "000" ] && [ "$code" -ge 200 ] && [ "$code" -lt 400 ]; then
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done
    fun_echo_error "timed out after ${timeout}s waiting for ${url} (last http code: '${code}')"
    return 1
}

# fun_wait_apisix [timeout_seconds] - the admin api answers once etcd is synced
fun_wait_apisix() {
    local timeout="${1:-60}" waited=0 code=""
    while [ "$waited" -lt "$timeout" ]; do
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 \
            -H "X-API-KEY: ${APISIX_API_KEY}" "${APISIX_ADMIN_URL}/routes" 2>/dev/null || true)
        if [ "$code" = "200" ]; then
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done
    fun_echo_error "timed out after ${timeout}s waiting for the apisix admin api (last http code: '${code}')"
    return 1
}

# fun_wait_status <url> <expected_code> [timeout_seconds]
#
# apisix picks a route up from etcd a moment after it was written, so the
# proxy is polled instead of being asked once. The wait never fails the case,
# the assertion that follows reports what was actually answered.
fun_wait_status() {
    local url="$1" expected="$2" timeout="${3:-20}" waited=0 code=""
    while [ "$waited" -lt "$timeout" ]; do
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$url" 2>/dev/null || true)
        if [ "$code" = "${expected}" ]; then
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done
    fun_echo_warn "timed out waiting for ${url} to answer ${expected} (last http code: '${code}')"
    return 0
}

# fun_wait_status_https <host> <port> <path> <expected_code> [timeout_seconds]
#
# The same wait as fun_wait_status, but for the ssl port of the data plane.
# The name of the host is only known to curl, the certificate is self signed
# and is not verified.
fun_wait_status_https() {
    local host="$1" port="$2" path="$3" expected="$4" timeout="${5:-20}"
    local waited=0 code=""

    while [ "${waited}" -lt "${timeout}" ]; do
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 -k \
            --resolve "${host}:${port}:127.0.0.1" \
            "https://${host}:${port}${path}" 2>/dev/null || true)
        if [ "${code}" = "${expected}" ]; then
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done

    fun_echo_warn "timed out waiting for https://${host}:${port}${path} to answer ${expected} (last http code: '${code}')"
    return 0
}

# fun_token_for <user> <pass> - the jwt of an account, empty when the login fails
#
# The token is written to stdout, so a case can log in as somebody else
# without losing the token of the admin account. A failed login is not an
# error here - a case wants to see a wrong password being rejected - so the
# function always returns 0 and the caller has to look at the empty token.
fun_token_for() {
    local user="$1" pass="$2"
    local body
    body=$(curl -s -X POST "${APISIXWEB_URL}/token/getToken" \
        --data-urlencode "name=$(fun_b64x2 "$user")" \
        --data-urlencode "pass=$(fun_b64x2 "$pass")" 2>/dev/null || true)

    if [ "$(printf '%s' "$body" | jq -r '.code' 2>/dev/null || echo '')" != "200" ]; then
        echo ""
        return 0
    fi

    local token
    token=$(printf '%s' "$body" | jq -r '.data // ""' 2>/dev/null || echo "")
    if [ "$token" = "null" ]; then
        token=""
    fi
    printf '%s' "$token"
    return 0
}

# fun_login [user] [pass] - fetch a jwt and remember it in E2E_TOKEN
fun_login() {
    local user="${1:-${E2E_USER}}" pass="${2:-${E2E_PASS}}"
    local token
    token=$(fun_token_for "${user}" "${pass}")

    if [ -z "${token}" ]; then
        fun_echo_error "login failed for user '${user}'"
        return 1
    fi

    E2E_TOKEN="${token}"
    return 0
}

# fun_http_capture <curl-args...>
#
# Runs curl exactly once and keeps the status code in E2E_HTTP_STATUS, the
# body in E2E_HTTP_BODY and the headers in E2E_HTTP_HEAD. Every helper below
# goes through this one, a request must never be sent twice: a delete would
# then hit a resource that is already gone.
fun_http_capture() {
    local out_file="${E2E_TMP_DIR}/.http-body"
    local head_file="${E2E_TMP_DIR}/.http-head"
    mkdir -p "${E2E_TMP_DIR}"
    E2E_HTTP_STATUS=$(curl -s -o "${out_file}" -D "${head_file}" -w '%{http_code}' "$@" 2>/dev/null || true)
    E2E_HTTP_BODY=$(cat "${out_file}" 2>/dev/null || echo "")
    E2E_HTTP_HEAD=$(cat "${head_file}" 2>/dev/null || echo "")
}

# fun_api_get <path> - authenticated GET against apisixWeb
fun_api_get() {
    local path="$1"
    fun_http_capture --max-time 15 \
        -H "Cookie: TOKEN=${E2E_TOKEN}; INSTID=${E2E_INSTID}" \
        "${APISIXWEB_URL}${path}"
}

# fun_api_post_json <path> <json_body> - authenticated POST with a json body
fun_api_post_json() {
    local path="$1" body="$2"
    fun_http_capture --max-time 30 \
        -X POST -H "Content-Type: application/json" \
        -H "Cookie: TOKEN=${E2E_TOKEN}; INSTID=${E2E_INSTID}" \
        --data-binary "$body" \
        "${APISIXWEB_URL}${path}"
}

# fun_api_post_form <path> <urlencoded_body> - authenticated POST, form encoded
fun_api_post_form() {
    local path="$1" body="$2"
    fun_http_capture --max-time 30 \
        -X POST -H "Content-Type: application/x-www-form-urlencoded" \
        -H "Cookie: TOKEN=${E2E_TOKEN}; INSTID=${E2E_INSTID}" \
        --data-binary "$body" \
        "${APISIXWEB_URL}${path}"
}

# fun_api_post_form_encoded <path> <field> [<field> ...] - authenticated POST,
# form encoded, the fields are encoded by curl
#
# The plain fun_api_post_form takes a body that is encoded already, this one
# takes the fields as they are and encodes them on the way.
fun_api_post_form_encoded() {
    local path="$1"
    shift

    local args=()
    local field
    for field in "$@"; do
        args+=(--data-urlencode "${field}")
    done

    fun_http_capture --max-time 30 \
        -X POST -H "Content-Type: application/x-www-form-urlencoded" \
        -H "Cookie: TOKEN=${E2E_TOKEN}; INSTID=${E2E_INSTID}" \
        "${args[@]}" \
        "${APISIXWEB_URL}${path}"
}

# fun_api_post_multipart <path> <field> [<field> ...] - authenticated POST with a
# multipart body, the fields are given as they are
#
# A field that starts with an @ is a file: "@/tmp/cert.pem" becomes the file
# /tmp/cert.pem.
fun_api_post_multipart() {
    local path="$1"
    shift

    local args=()
    local field
    for field in "$@"; do
        args+=(--form "${field}")
    done

    fun_http_capture --max-time 30 \
        -X POST -H "Cookie: TOKEN=${E2E_TOKEN}; INSTID=${E2E_INSTID}" \
        "${args[@]}" \
        "${APISIXWEB_URL}${path}"
}

# fun_ensure_instance - point the apisix instance of the database at the apisix
# of the e2e stack
#
# The instance is seeded with an address that does not exist in a ci runner.
# Case 02 moves it, a case that is run on its own has to move it as well.
fun_ensure_instance() {
    fun_api_post_form "/api/inst/update" \
        "u=update&id=${E2E_INSTID}&name=default&url=${APISIX_ADMIN_ROOT}&apiKey=${APISIX_API_KEY}"

    if [ "$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.code' 2>/dev/null || echo '')" != "200" ]; then
        fun_echo_error "the apisix instance could not be pointed at ${APISIX_ADMIN_ROOT}"
        return 1
    fi
    return 0
}

# fun_api_get_anon <path> - a GET without the token cookie
#
# The admin pages answer with a redirect to the login when there is no token,
# the api answers with 401. The redirect is not followed, the status is what
# the case looks at.
fun_api_get_anon() {
    local path="$1"
    fun_http_capture --max-time 15 "${APISIXWEB_URL}${path}"
}

# fun_apisix_get <path-under-/apisix/admin> - read the apisix admin api directly
fun_apisix_get() {
    local path="$1"
    fun_http_capture --max-time 15 \
        -H "X-API-KEY: ${APISIX_API_KEY}" \
        "${APISIX_ADMIN_URL}${path}"
}

# fun_apisix_del <path-under-/apisix/admin> - remove a resource from apisix
fun_apisix_del() {
    local path="$1"
    fun_http_capture --max-time 15 \
        -X DELETE -H "X-API-KEY: ${APISIX_API_KEY}" \
        "${APISIX_ADMIN_URL}${path}"
}

# fun_proxy_get <path> - call the apisix data plane
fun_proxy_get() {
    local path="$1"
    fun_http_capture --max-time 15 "${APISIX_PROXY_URL}${path}"
}

# fun_proxy_get_with_header <header> <value> <path> - call the data plane with a
# header, the plugins that check a credential read one
fun_proxy_get_with_header() {
    local header="$1" value="$2" path="$3"
    fun_http_capture --max-time 15 \
        -H "${header}: ${value}" \
        "${APISIX_PROXY_URL}${path}"
}

# fun_proxy_get_https <host> <port> <path> - call the ssl port of the data plane
#
# The certificate is self signed, so it is not verified - the point of the call
# is that apisix serves the certificate of the ssl object.
fun_proxy_get_https() {
    local host="$1" port="$2" path="$3"
    fun_http_capture --max-time 15 -k \
        --resolve "${host}:${port}:127.0.0.1" \
        "https://${host}:${port}${path}"
}


# ---------------------------------------------------------------------------
# the jar
# ---------------------------------------------------------------------------

# fun_prepare_jar - find the jar to test, build the project when there is none
fun_prepare_jar() {
    if [ -n "${E2E_JAR:-}" ]; then
        if [ ! -f "${E2E_JAR}" ]; then
            fun_echo_error "E2E_JAR=${E2E_JAR} does not exist"
            exit 1
        fi
        fun_echo_info "using the jar ${E2E_JAR}"
        return 0
    fi

    local jar
    jar=$(ls -1 "${E2E_PROJECT_DIR}/target"/apisixWeb-*.jar 2>/dev/null | head -n1 || true)
    if [ -n "${jar}" ]; then
        E2E_JAR="${jar}"
        fun_echo_info "using the jar ${E2E_JAR}"
        return 0
    fi

    fun_echo_info "no jar in target/, building the project"
    (cd "${E2E_PROJECT_DIR}" && ./mvnw -B clean package \
        -Dmaven.test.skip=true -Dcheckstyle.skip=true -Dspotbugs.skip=true)

    jar=$(ls -1 "${E2E_PROJECT_DIR}/target"/apisixWeb-*.jar 2>/dev/null | head -n1 || true)
    if [ -z "${jar}" ]; then
        fun_echo_error "the build did not produce a jar"
        exit 1
    fi
    E2E_JAR="${jar}"
    fun_echo_info "using the jar ${E2E_JAR}"
}
