#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# apisixWeb E2E - entry point.
#
#   ./scripts/e2e/run-e2e.sh              run the whole suite on h2
#   ./scripts/e2e/run-e2e.sh 04           run the cases whose name starts with 04
#
# The suite runs against every database backend the app supports, one leg per
# backend. The backend is picked with E2E_DB:
#
#   h2            the embedded database, the file lives in the project home
#   sqlite        the embedded database, the file lives in the project home
#   postgresql    postgres:16-alpine in docker
#   mysql57       mysql:5.7 in docker, the oldest version the app supports
#   mysql8        mysql:8.4 in docker, the current long term support release
#   all           every one of them, one after the other
#
# Environment:
#   E2E_JAR          the apisixWeb jar to test, built from target/ when missing
#   E2E_DB           the database backend of the leg, h2 by default
#   E2E_ETCD_PORT    the port etcd listens on, 2379 by default
#   E2E_ETCD_PEER_PORT  the peer port of etcd, 2380 by default
#   E2E_SKIP_SILO=1  leave the object storage out of the stack
#   E2E_KEEP_STACK=1 keep the containers running after the suite
# ---------------------------------------------------------------------------

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
CASES_DIR="${SCRIPT_DIR}/cases"

# the database backends come first, they know the directories of the leg
# shellcheck source=database.sh
. "${SCRIPT_DIR}/database.sh"
# shellcheck source=lib.sh
. "${SCRIPT_DIR}/lib.sh"
# shellcheck source=stack.sh
. "${SCRIPT_DIR}/stack.sh"

E2E_CASE_FILTER="${1:-}"
E2E_PASSED_CASES=0
E2E_FAILED_CASES=0
E2E_FAILED_NAMES=""


# ---------------------------------------------------------------------------
# cases
# ---------------------------------------------------------------------------

fun_run_cases() {
    local case_file name
    for case_file in "${CASES_DIR}"/*.sh; do
        [ -f "${case_file}" ] || continue

        name=$(basename "${case_file}" .sh)

        if [ -n "${E2E_CASE_FILTER}" ] && [[ "${name}" != "${E2E_CASE_FILTER}"* ]]; then
            continue
        fi

        if [ "${name}" = "07-silo" ] && [ "${E2E_SKIP_SILO:-0}" = "1" ]; then
            fun_echo_warn "skipping ${name} (E2E_SKIP_SILO=1)"
            continue
        fi

        echo
        fun_echo_info "running case ${name}"
        if bash "${case_file}"; then
            E2E_PASSED_CASES=$((E2E_PASSED_CASES + 1))
        else
            E2E_FAILED_CASES=$((E2E_FAILED_CASES + 1))
            E2E_FAILED_NAMES="${E2E_FAILED_NAMES} ${name}"
        fi
    done
}


# ---------------------------------------------------------------------------
# the legs of the matrix
# ---------------------------------------------------------------------------

# fun_run_leg <backend> - the whole suite on one backend
#
# Every leg gets a stack of its own: the databases of the servers are started
# without a volume and the apisix of the leg starts with an empty etcd, so a
# leg never sees what the one before it left behind.
fun_run_leg() {
    local db="$1"

    if ! fun_db_apply "${db}"; then
        return 1
    fi

    E2E_PASSED_CASES=0
    E2E_FAILED_CASES=0
    E2E_FAILED_NAMES=""

    echo
    echo "================================================================"
    echo " database: $(fun_db_describe)"
    echo "================================================================"

    if ! fun_stack_up; then
        fun_stack_dump_logs
        fun_stack_down
        echo
        echo "${E2E_C_RED}[${E2E_DB}] the stack did not come up${E2E_C_RESET}"
        return 1
    fi

    fun_run_cases

    # the logs of the containers are only readable while they are running
    if [ "${E2E_FAILED_CASES}" -ne 0 ]; then
        fun_stack_dump_logs
    fi

    fun_stack_down

    echo
    if [ "${E2E_FAILED_CASES}" -eq 0 ]; then
        echo "${E2E_C_GREEN}[${E2E_DB}] all ${E2E_PASSED_CASES} cases passed${E2E_C_RESET}"
        return 0
    fi

    echo "${E2E_C_RED}[${E2E_DB}] ${E2E_FAILED_CASES} of $((E2E_PASSED_CASES + E2E_FAILED_CASES)) cases failed:${E2E_C_RESET}${E2E_FAILED_NAMES}"
    return 1
}


# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------

fun_on_exit() {
    local exit_code=$?
    set +e
    if [ "${exit_code}" -ne 0 ]; then
        fun_stack_dump_logs
    fi
    fun_stack_down
    exit "${exit_code}"
}

fun_main() {
    echo "apisixWeb E2E"
    echo "  apisixWeb   ${APISIXWEB_URL}"
    echo "  apisix      ${APISIX_ADMIN_ROOT} (admin) / ${APISIX_PROXY_URL} (proxy)"
    echo

    fun_prepare_jar

    trap fun_on_exit EXIT

    local requested="${E2E_DB}"
    local failed=""

    if [ "${requested}" = "all" ]; then
        local db
        for db in $(fun_db_profiles); do
            fun_run_leg "${db}" || failed="${failed} ${db}"
        done
    else
        fun_run_leg "${requested}" || failed="${failed} ${requested}"
    fi

    echo
    if [ -z "${failed}" ]; then
        echo "${E2E_C_GREEN}all legs passed${E2E_C_RESET}"
        exit 0
    fi

    echo "${E2E_C_RED}these legs failed:${E2E_C_RESET}${failed}"
    exit 1
}

fun_main "$@"
