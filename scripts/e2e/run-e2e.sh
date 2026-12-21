#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# apisixWeb E2E - entry point.
#
#   ./scripts/e2e/run-e2e.sh              run the whole suite
#   ./scripts/e2e/run-e2e.sh 04           run the cases whose name starts with 04
#
# Environment:
#   E2E_JAR          the apisixWeb jar to test, built from target/ when missing
#   E2E_ETCD_PORT    the port etcd listens on, 2379 by default
#   E2E_ETCD_PEER_PORT  the peer port of etcd, 2380 by default
#   E2E_SKIP_SILO=1  leave the object storage out of the stack
#   E2E_KEEP_STACK=1 keep the containers running after the suite
# ---------------------------------------------------------------------------

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
PROJECT_DIR=$(cd "${SCRIPT_DIR}/../.." > /dev/null 2>&1 && pwd -P)
CASES_DIR="${SCRIPT_DIR}/cases"

# shellcheck source=lib.sh
. "${SCRIPT_DIR}/lib.sh"
# shellcheck source=stack.sh
. "${SCRIPT_DIR}/stack.sh"

E2E_CASE_FILTER="${1:-}"
E2E_PASSED_CASES=0
E2E_FAILED_CASES=0
E2E_FAILED_NAMES=""


# ---------------------------------------------------------------------------
# jar
# ---------------------------------------------------------------------------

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
    jar=$(ls -1 "${PROJECT_DIR}/target"/apisixWeb-*.jar 2>/dev/null | head -n1 || true)
    if [ -n "${jar}" ]; then
        E2E_JAR="${jar}"
        fun_echo_info "using the jar ${E2E_JAR}"
        return 0
    fi

    fun_echo_info "no jar in target/, building the project"
    (cd "${PROJECT_DIR}" && ./mvnw -B clean package \
        -Dmaven.test.skip=true -Dcheckstyle.skip=true -Dspotbugs.skip=true)

    jar=$(ls -1 "${PROJECT_DIR}/target"/apisixWeb-*.jar 2>/dev/null | head -n1 || true)
    if [ -z "${jar}" ]; then
        fun_echo_error "the build did not produce a jar"
        exit 1
    fi
    E2E_JAR="${jar}"
    fun_echo_info "using the jar ${E2E_JAR}"
}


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
    fun_stack_up

    fun_run_cases

    echo
    if [ "${E2E_FAILED_CASES}" -eq 0 ]; then
        echo "${E2E_C_GREEN}all ${E2E_PASSED_CASES} cases passed${E2E_C_RESET}"
        exit 0
    fi

    echo "${E2E_C_RED}${E2E_FAILED_CASES} of $((E2E_PASSED_CASES + E2E_FAILED_CASES)) cases failed:${E2E_C_RESET}${E2E_FAILED_NAMES}"
    exit 1
}

fun_main "$@"
