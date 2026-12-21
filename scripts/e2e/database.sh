#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# apisixWeb E2E - the database backends.
#
# The suite runs against every backend the app supports, one leg per backend.
# The backend is picked with E2E_DB:
#
#   h2            the embedded database, the file lives in the project home
#   sqlite        the embedded database, the file lives in the project home
#   postgresql    postgres:16-alpine in docker
#   mysql57       mysql:5.7 in docker, the oldest version the app supports
#   mysql8        mysql:8.4 in docker, the current long term support release
#   all           every one of them, one after the other
#
# The file only defines variables and functions, it never runs anything by
# itself. It is sourced before lib.sh, so that the directories of the backend
# are known before lib.sh picks its defaults.
# ---------------------------------------------------------------------------

# the backend of this run
E2E_DB="${E2E_DB:-h2}"

# the directories of the run, one set per backend so that the legs of the
# matrix do not step on each other
E2E_TMP_DIR="${E2E_TMP_DIR:-/tmp/apisixweb-e2e}"

# what the user asked for, it wins over the directories of the backend
E2E_GIVEN_LOG_DIR="${E2E_LOG_DIR:-}"
E2E_GIVEN_STACK_HOME="${E2E_STACK_HOME:-}"

E2E_LOG_DIR="${E2E_GIVEN_LOG_DIR:-${E2E_TMP_DIR}/logs/${E2E_DB}}"
E2E_STACK_HOME="${E2E_GIVEN_STACK_HOME:-${E2E_TMP_DIR}/${E2E_DB}}"

# --- the images -------------------------------------------------------------
# they can be overridden from the environment
db_postgres_image="${db_postgres_image:-postgres:16-alpine}"
# mysql 5.7 is the oldest version the app supports, it is the one that refuses
# a TIMESTAMP column without an explicit NULL
db_mysql57_image="${db_mysql57_image:-mysql:5.7}"
db_mysql8_image="${db_mysql8_image:-mysql:8.4}"

# --- the credentials --------------------------------------------------------
db_user="${db_user:-apisixweb}"
db_pass="${db_pass:-apisixweb}"
db_name="${db_name:-apisixweb}"

# --- the ports --------------------------------------------------------------
# the databases are published on these ports, they have to be free
db_postgres_port="${db_postgres_port:-35432}"
db_mysql57_port="${db_mysql57_port:-33306}"
db_mysql8_port="${db_mysql8_port:-33307}"

# --- the container ----------------------------------------------------------
db_container="${db_container:-e2e-db}"

# --- what fun_db_select fills in -------------------------------------------
E2E_DB_TYPE=""
E2E_DB_IMAGE=""
E2E_DB_PORT=""
E2E_DB_CONTAINER_PORT=""
E2E_DB_USER=""
E2E_DB_PASS=""
E2E_DB_NAME=""
E2E_DB_JAVA_ARGS=()


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

fun_db_rm() {
    docker rm -f "$1" >/dev/null 2>&1 || true
}


# ---------------------------------------------------------------------------
# the backends
# ---------------------------------------------------------------------------

# fun_db_profiles - the names of the backends
fun_db_profiles() {
    echo "h2 sqlite postgresql mysql57 mysql8"
}

# fun_db_select <name> - the details of a backend
fun_db_select() {
    local name="$1"

    E2E_DB_TYPE=""
    E2E_DB_IMAGE=""
    E2E_DB_PORT=""
    E2E_DB_CONTAINER_PORT=""
    E2E_DB_USER=""
    E2E_DB_PASS=""
    E2E_DB_NAME=""
    E2E_DB_JAVA_ARGS=()

    case "${name}" in
        h2)
            E2E_DB_TYPE="h2"
            ;;
        sqlite)
            E2E_DB_TYPE="sqlite"
            ;;
        postgresql)
            E2E_DB_TYPE="postgresql"
            E2E_DB_IMAGE="${db_postgres_image}"
            E2E_DB_PORT="${db_postgres_port}"
            E2E_DB_CONTAINER_PORT="5432"
            E2E_DB_USER="${db_user}"
            E2E_DB_PASS="${db_pass}"
            E2E_DB_NAME="${db_name}"
            ;;
        mysql57)
            E2E_DB_TYPE="mysql"
            E2E_DB_IMAGE="${db_mysql57_image}"
            E2E_DB_PORT="${db_mysql57_port}"
            E2E_DB_CONTAINER_PORT="3306"
            E2E_DB_USER="root"
            E2E_DB_PASS="${db_pass}"
            E2E_DB_NAME="${db_name}"
            ;;
        mysql8)
            E2E_DB_TYPE="mysql"
            E2E_DB_IMAGE="${db_mysql8_image}"
            E2E_DB_PORT="${db_mysql8_port}"
            E2E_DB_CONTAINER_PORT="3306"
            E2E_DB_USER="root"
            E2E_DB_PASS="${db_pass}"
            E2E_DB_NAME="${db_name}"
            ;;
        *)
            fun_echo_error "unknown database backend '${name}', use one of: $(fun_db_profiles | tr ' ' ', ') or all"
            return 1
            ;;
    esac

    fun_db_java_args
    return 0
}

# fun_db_apply <name> - pick the backend of a leg and its directories
fun_db_apply() {
    local name="$1"

    E2E_DB="${name}"
    E2E_LOG_DIR="${E2E_GIVEN_LOG_DIR:-${E2E_TMP_DIR}/logs/${name}}"
    E2E_STACK_HOME="${E2E_GIVEN_STACK_HOME:-${E2E_TMP_DIR}/${name}}"

    fun_db_select "${name}"
}

# fun_db_java_args - the arguments that tell the app which database to use
#
# h2 and sqlite keep their file in the project home, they have no connection
# to configure. The other two need the url of the server.
fun_db_java_args() {
    E2E_DB_JAVA_ARGS=("--spring.database.type=${E2E_DB_TYPE}")

    if [ -z "${E2E_DB_PORT}" ]; then
        return 0
    fi

    local url
    case "${E2E_DB_TYPE}" in
        postgresql)
            url="jdbc:postgresql://127.0.0.1:${E2E_DB_PORT}/${E2E_DB_NAME}"
            ;;
        mysql)
            # allowPublicKeyRetrieval is needed for the caching_sha2_password
            # of mysql 8, the server has not cached the password yet
            url="jdbc:mysql://127.0.0.1:${E2E_DB_PORT}/${E2E_DB_NAME}?useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=Asia/Shanghai"
            ;;
        *)
            return 0
            ;;
    esac

    E2E_DB_JAVA_ARGS+=(
        "--spring.datasource.url=${url}"
        "--spring.datasource.username=${E2E_DB_USER}"
        "--spring.datasource.password=${E2E_DB_PASS}"
    )
}

# fun_db_describe - one line about the backend of this run
fun_db_describe() {
    if [ -z "${E2E_DB_IMAGE}" ]; then
        echo "${E2E_DB} (an embedded ${E2E_DB_TYPE} file in the project home)"
        return 0
    fi
    echo "${E2E_DB} (${E2E_DB_IMAGE} on 127.0.0.1:${E2E_DB_PORT})"
}


# ---------------------------------------------------------------------------
# the database server
# ---------------------------------------------------------------------------

# fun_db_start - bring the database of the backend up
#
# The container is started without a volume, so every run starts with an empty
# database and the migrations seed it from scratch.
fun_db_start() {
    if [ -z "${E2E_DB_IMAGE}" ]; then
        fun_echo_info "the database is an embedded ${E2E_DB_TYPE} file in the project home"
        return 0
    fi

    fun_echo_info "starting ${db_container} (${E2E_DB_IMAGE})"

    docker image inspect "${E2E_DB_IMAGE}" >/dev/null 2>&1 || docker pull "${E2E_DB_IMAGE}" >/dev/null

    fun_db_rm "${db_container}"

    fun_wait_port_free "${E2E_DB_PORT}" 30 \
        || fun_echo_error "port ${E2E_DB_PORT} is busy, the database will not start"

    case "${E2E_DB_TYPE}" in
        postgresql) fun_db_start_postgresql ;;
        mysql) fun_db_start_mysql ;;
        *) fun_echo_error "no way to start a '${E2E_DB_TYPE}' server"; return 1 ;;
    esac
}

fun_db_start_postgresql() {
    docker run -d --name "${db_container}" \
        -e POSTGRES_USER="${E2E_DB_USER}" \
        -e POSTGRES_PASSWORD="${E2E_DB_PASS}" \
        -e POSTGRES_DB="${E2E_DB_NAME}" \
        -p "127.0.0.1:${E2E_DB_PORT}:${E2E_DB_CONTAINER_PORT}" \
        "${E2E_DB_IMAGE}" >/dev/null

    local waited=0
    while [ "${waited}" -lt 90 ]; do
        if docker exec "${db_container}" pg_isready \
            -U "${E2E_DB_USER}" -d "${E2E_DB_NAME}" >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done

    fun_echo_error "postgres did not become ready"
    return 1
}

fun_db_start_mysql() {
    docker run -d --name "${db_container}" \
        -e MYSQL_ROOT_PASSWORD="${E2E_DB_PASS}" \
        -e MYSQL_DATABASE="${E2E_DB_NAME}" \
        -p "127.0.0.1:${E2E_DB_PORT}:${E2E_DB_CONTAINER_PORT}" \
        "${E2E_DB_IMAGE}" >/dev/null

    # the server answers while it is still initialising, the database has to
    # be there before the app is allowed to connect to it
    local waited=0
    while [ "${waited}" -lt 150 ]; do
        if docker exec "${db_container}" mysqladmin ping -h 127.0.0.1 -uroot -p"${E2E_DB_PASS}" >/dev/null 2>&1 \
            && docker exec "${db_container}" mysql -h 127.0.0.1 -uroot -p"${E2E_DB_PASS}" \
            -e "use ${E2E_DB_NAME}" >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done

    fun_echo_error "mysql did not become ready"
    return 1
}

# fun_db_stop - remove the database of the backend
fun_db_stop() {
    if [ -z "${E2E_DB_IMAGE}" ]; then
        return 0
    fi

    fun_db_rm "${db_container}"

    fun_wait_port_free "${E2E_DB_PORT}" 30 >/dev/null 2>&1 || true
}

# fun_db_dump_logs - the log of the database server
fun_db_dump_logs() {
    if [ -z "${E2E_DB_IMAGE}" ]; then
        return 0
    fi

    mkdir -p "${E2E_LOG_DIR}"
    fun_dump_container_log "${db_container}" "${E2E_LOG_DIR}/database.log"
}
