#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# apisixWeb E2E - the databases.
#
# Every database the app supports has to work: the migrations have to run
# there and the app has to start on the schema they leave behind. A database
# that is skipped silently looks like it works - the tables are simply not
# there.
#
#   ./scripts/e2e/verify-databases.sh
#
# Environment:
#   E2E_JAR        the jar to test, built from target/ when missing
#   E2E_DB_MODE    "local" (default) starts the databases in docker,
#                  "external" uses the connection details below
#   PG_URL / PG_USER / PG_PASS                 postgres connection
#   MYSQL_URL / MYSQL_USER / MYSQL_PASS        mysql connection
#
# The postgres and the mysql server are the ones of the docker images below -
# the mysql one is 5.7 on purpose, it is the oldest one the app claims to
# support.
# ---------------------------------------------------------------------------

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)

# shellcheck source=lib.sh
. "${SCRIPT_DIR}/lib.sh"

E2E_CASE_NAME="verify-databases"

pg_image="${pg_image:-postgres:16-alpine}"
mysql_image="${mysql_image:-mysql:5.7}"

pg_container="e2e-db-postgres"
mysql_container="e2e-db-mysql"

# the ports the databases are published on, they have to be free
E2E_PG_PORT="${E2E_PG_PORT:-35432}"
E2E_MYSQL_PORT="${E2E_MYSQL_PORT:-33306}"
# the port the app listens on while it is checked against a database
E2E_DB_APP_PORT="${E2E_DB_APP_PORT:-38081}"

E2E_DB_MODE="${E2E_DB_MODE:-local}"

PG_URL="${PG_URL:-jdbc:postgresql://127.0.0.1:${E2E_PG_PORT}/apisixweb}"
PG_USER="${PG_USER:-apisixweb}"
PG_PASS="${PG_PASS:-apisixweb}"

MYSQL_URL="${MYSQL_URL:-jdbc:mysql://127.0.0.1:${E2E_MYSQL_PORT}/apisixweb?useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=Asia/Shanghai}"
MYSQL_USER="${MYSQL_USER:-root}"
MYSQL_PASS="${MYSQL_PASS:-apisixweb}"

# the instance the migration seeds
SEEDED_INST_URL="http://192.168.66.100:9180"


# ---------------------------------------------------------------------------
# the databases
# ---------------------------------------------------------------------------

fun_db_rm() {
    docker rm -f "$1" >/dev/null 2>&1 || true
}

fun_db_start_postgres() {
    fun_echo_info "starting ${pg_container} (${pg_image})"
    fun_db_rm "${pg_container}"

    docker run -d --name "${pg_container}" \
        -e POSTGRES_USER=apisixweb \
        -e POSTGRES_PASSWORD=apisixweb \
        -e POSTGRES_DB=apisixweb \
        -p "127.0.0.1:${E2E_PG_PORT}:5432" \
        "${pg_image}" >/dev/null

    local waited=0
    while [ "${waited}" -lt 90 ]; do
        if docker exec "${pg_container}" pg_isready -U apisixweb -d apisixweb >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done

    fun_echo_error "postgres did not become ready"
    return 1
}

fun_db_start_mysql() {
    fun_echo_info "starting ${mysql_container} (${mysql_image})"
    fun_db_rm "${mysql_container}"

    docker run -d --name "${mysql_container}" \
        -e MYSQL_ROOT_PASSWORD=apisixweb \
        -e MYSQL_DATABASE=apisixweb \
        -p "127.0.0.1:${E2E_MYSQL_PORT}:3306" \
        "${mysql_image}" >/dev/null

    local waited=0
    while [ "${waited}" -lt 120 ]; do
        if docker exec "${mysql_container}" mysqladmin ping -h 127.0.0.1 -uroot -papisixweb >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done

    fun_echo_error "mysql did not become ready"
    return 1
}

fun_db_stop() {
    fun_db_rm "${mysql_container}"
    fun_db_rm "${pg_container}"
}


# ---------------------------------------------------------------------------
# the check
# ---------------------------------------------------------------------------

# fun_db_check <name> <type> <url> <user> <pass> <port>
#
# Starts the app against the database and asks it for the data of the
# migration - the seeded admin account and the seeded instance. Both of them
# only exist when the migration ran.
fun_db_check() {
    local name="$1" dbtype="$2" url="$3" user="$4" pass="$5" port="$6"
    local base="http://127.0.0.1:${port}"
    local home="${E2E_TMP_DIR}/db-${name}"
    local log="${E2E_LOG_DIR}/apisixweb-${name}.log"

    mkdir -p "${home}"
    mkdir -p "${E2E_LOG_DIR}"

    # a fresh home, so the database is built from scratch every time
    find "${home}" -mindepth 1 -delete >/dev/null 2>&1 || true

    fun_echo_info "starting apisixWeb on ${name} (${dbtype})"

    # sqlite keeps its file in the project home, it has no connection to
    # configure
    local db_args=()
    if [ -n "${url}" ]; then
        db_args=(
            "--spring.datasource.url=${url}"
            "--spring.datasource.username=${user}"
            "--spring.datasource.password=${pass}"
        )
    fi

    java -jar "${E2E_JAR}" \
        --server.port="${port}" \
        --project.home="${home}" \
        --jwt.secret="${E2E_JWT_SECRET}" \
        --spring.database.type="${dbtype}" \
        "${db_args[@]}" \
        > "${log}" 2>&1 &
    local pid=$!

    # the app has to come up on the migrated schema
    if ! fun_wait_http "${base}/" 120; then
        fun_assert_fail "apisixWeb starts on ${name} (see ${log})"
        kill "${pid}" >/dev/null 2>&1 || true
        wait "${pid}" 2>/dev/null || true
        return 1
    fi
    fun_assert_ok "apisixWeb starts on ${name}"

    # the seeded admin can only log in when the migration ran
    local body
    body=$(curl -s -X POST "${base}/token/getToken" \
        --data-urlencode "name=$(fun_b64x2 "${E2E_USER}")" \
        --data-urlencode "pass=$(fun_b64x2 "${E2E_PASS}")" 2>/dev/null || true)
    fun_assert_json "${body}" ".code" "200" "the admin of the migration logs in on ${name}"

    # the instance of the migration is in the database
    local token
    token=$(printf '%s' "${body}" | jq -r '.data // empty' 2>/dev/null || echo "")
    if [ -n "${token}" ] && [ "${token}" != "null" ]; then
        fun_http_capture --max-time 15 \
            -H "Cookie: TOKEN=${token}; INSTID=${E2E_INSTID}" \
            "${base}/api/inst/get?id=1"
        fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "the instance of the migration is readable on ${name}"
        fun_assert_json "${E2E_HTTP_BODY}" ".data.url" "${SEEDED_INST_URL}" \
            "the migration seeded the instance on ${name}"
    else
        fun_assert_fail "the login on ${name} returned no token"
    fi

    kill "${pid}" >/dev/null 2>&1 || true
    wait "${pid}" 2>/dev/null || true
}


# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------

fun_main() {
    echo "apisixWeb E2E - the databases"
    echo

    fun_prepare_jar

    if [ "${E2E_DB_MODE}" = "local" ]; then
        fun_db_start_postgres
        fun_db_start_mysql
        trap fun_db_stop EXIT
    else
        fun_echo_info "using the databases of the environment"
    fi

    fun_db_check "postgresql" "postgresql" "${PG_URL}" "${PG_USER}" "${PG_PASS}" "${E2E_DB_APP_PORT}"
    fun_db_check "mysql" "mysql" "${MYSQL_URL}" "${MYSQL_USER}" "${MYSQL_PASS}" "$((E2E_DB_APP_PORT + 1))"
    fun_db_check "sqlite" "sqlite" "" "" "" "$((E2E_DB_APP_PORT + 2))"

    fun_assert_summary
}

fun_main "$@"
