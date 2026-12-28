#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# apisixWeb E2E - stack lifecycle.
#
# Brings up everything the suite talks to:
#
#   etcd            quay.io/coreos/etcd        2379
#   apisix          apache/apisix              9180 admin / 9080 proxy / 9443 ssl / 9100 stream
#   go-httpbin      mccutchen/go-httpbin       9991   (upstream)
#   echo            alpine/socat               19992  (tcp upstream)
#   silo            pgsty/silo                 19000 s3 / 19001 console
#   database        the backend of the leg, see database.sh
#   apisixWeb       the built jar, run as a plain process   28080
#
# Everything runs with the host network, so apisix reaches the upstreams on
# 127.0.0.1 - exactly like the scripts in scripts/ do.
#
# The container names are prefixed with "e2e-" so that a stack started by
# install-apisix.sh on the same machine is left alone.
# ---------------------------------------------------------------------------

etcd_image="${etcd_image:-quay.io/coreos/etcd:v3.5.13}"
apisix_image="${apisix_image:-apache/apisix:3.16.0-debian}"
# the upstream only tags "latest", pin it by digest so the suite keeps working
# the same way
httpbin_image="${httpbin_image:-mccutchen/go-httpbin@sha256:873b4fdb27fe7cc66fa12cb9362574e1b0bf31df7ca8a71b2502988327a0b8a4}"
silo_image="${silo_image:-pgsty/silo:RELEASE.2026-12-16T00-00-00Z}"
silo_mc_image="${silo_mc_image:-pgsty/mc:RELEASE.2026-12-16T00-00-00Z}"
# a tcp echo server, the upstream of the stream route case
echo_image="${echo_image:-alpine/socat}"
# a tiny image that runs as root, it empties the data dirs that the
# containers have written
cleanup_image="${cleanup_image:-alpine/socat}"
etcd_name="${etcd_name:-e2e-etcd}"
apisix_name="${apisix_name:-e2e-apisix}"
httpbin_name="${httpbin_name:-e2e-httpbin}"
silo_name="${silo_name:-e2e-silo}"
echo_name="${echo_name:-e2e-echo}"

# the ports etcd listens on, they have to be free on the machine running the suite
E2E_ETCD_PORT="${E2E_ETCD_PORT:-2379}"
E2E_ETCD_PEER_PORT="${E2E_ETCD_PEER_PORT:-2380}"

# the certificate renewal task runs at 2 am, the suite runs it every few seconds
E2E_CERT_RENEW_CRON="${E2E_CERT_RENEW_CRON:-0/5 * * * * ?}"

E2E_STACK_HOME="${E2E_STACK_HOME:-${E2E_TMP_DIR:-/tmp/apisixweb-e2e}}"
E2E_APISIXWEB_PID=""
E2E_JAR="${E2E_JAR:-}"

# the database of the leg fills this in, see database.sh
if [ -z "${E2E_DB_JAVA_ARGS+x}" ]; then
    E2E_DB_JAVA_ARGS=()
fi


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

fun_stack_rm() {
    docker rm -f "$1" >/dev/null 2>&1 || true
}

# fun_stack_reset_dir <dir> - empty a directory without removing the directory
#
# The data of etcd is written by the container, so the files in it belong to
# root and the user that runs the suite cannot delete them. A container that
# runs as root empties the directory when the plain delete did not get
# everything - a run has to start from the same state as the one before it.
fun_stack_reset_dir() {
    local dir="$1"
    mkdir -p "${dir}"
    find "${dir}" -mindepth 1 -delete >/dev/null 2>&1 || true

    if [ -n "$(find "${dir}" -mindepth 1 -maxdepth 1 2>/dev/null)" ]; then
        docker run --rm --entrypoint sh -v "${dir}:/d" "${cleanup_image}" \
            -c 'rm -rf /d/*' >/dev/null 2>&1 || true
    fi
}

# the port helpers live in lib.sh, the database backends use them as well:
# fun_port_in_use <port> - is something listening on the port
# fun_wait_port_free <port> [timeout_seconds] - wait until the port is free

# the ports apisix binds, they have to be free before it is started
APISIX_STACK_PORTS="9080 9180 9443 9100"

# the port of the tcp echo server
E2E_ECHO_PORT="${E2E_ECHO_PORT:-19992}"

fun_stack_write_etcd_conf() {
    mkdir -p "${E2E_STACK_HOME}/etcd/etc/etcd"
    mkdir -p "${E2E_STACK_HOME}/etcd/var/lib/etcd"

    cat > "${E2E_STACK_HOME}/etcd/etc/etcd/etcd.conf.yml" <<EOF
name: 'default'
data-dir: /var/lib/etcd
enable-v2: false
debug: false
logger: zap
log-outputs: [stderr]
listen-client-urls: http://0.0.0.0:${E2E_ETCD_PORT}
advertise-client-urls: http://127.0.0.1:${E2E_ETCD_PORT}
listen-peer-urls: http://127.0.0.1:${E2E_ETCD_PEER_PORT}
initial-advertise-peer-urls: http://127.0.0.1:${E2E_ETCD_PEER_PORT}
initial-cluster: default=http://127.0.0.1:${E2E_ETCD_PEER_PORT}
initial-cluster-state: new
EOF
}

fun_stack_write_apisix_conf() {
    mkdir -p "${E2E_STACK_HOME}/apisix/conf"

    # modelled on install-apisix.sh, without the privileged 80/443 listeners
    cat > "${E2E_STACK_HOME}/apisix/conf/config.yaml" <<EOF
apisix:
  node_listen:
    - 9080
  proxy_mode: "http&stream"
  ssl:
    enable: true
    listen:
      - port: 9443
  enable_ipv6: false
  stream_proxy:
    tcp:
      - 9100

deployment:
  role: traditional
  role_traditional:
    config_provider: etcd

  etcd:
    host: ["http://127.0.0.1:${E2E_ETCD_PORT}"]
    prefix: "/apisix"
    timeout: 30
  admin:
    allow_admin:
      - 0.0.0.0/0
    admin_key:
      - name: admin
        key: ${APISIX_API_KEY}
        role: admin
EOF
}


# ---------------------------------------------------------------------------
# components
# ---------------------------------------------------------------------------

fun_stack_up_etcd() {
    fun_echo_info "starting ${etcd_name} (${etcd_image})"
    fun_stack_write_etcd_conf

    # a stale data dir would make etcd refuse to start as a new member
    fun_stack_reset_dir "${E2E_STACK_HOME}/etcd/var/lib/etcd"

    fun_stack_rm "${etcd_name}"

    # the ports of a previous run are still held for a moment
    fun_wait_port_free "${E2E_ETCD_PORT}" 30 \
        || fun_echo_error "port ${E2E_ETCD_PORT} is busy, etcd will not start"
    fun_wait_port_free "${E2E_ETCD_PEER_PORT}" 30 \
        || fun_echo_error "port ${E2E_ETCD_PEER_PORT} is busy, etcd will not start"

    docker run -d --name "${etcd_name}" \
        --restart always \
        --net host \
        --ulimit nofile=40000:40000 \
        -v "${E2E_STACK_HOME}/etcd/etc/etcd:/etc/etcd" \
        -v "${E2E_STACK_HOME}/etcd/var/lib/etcd:/var/lib/etcd" \
        "${etcd_image}" etcd --config-file /etc/etcd/etcd.conf.yml >/dev/null

    fun_wait_http "http://127.0.0.1:${E2E_ETCD_PORT}/health" 60 \
        || fun_echo_error "etcd did not become healthy"
}

fun_stack_up_apisix() {
    fun_echo_info "starting ${apisix_name} (${apisix_image})"
    fun_stack_write_apisix_conf

    fun_stack_rm "${apisix_name}"

    # the ports of a previous run are still held for a moment
    local port
    for port in ${APISIX_STACK_PORTS}; do
        fun_wait_port_free "${port}" 30 \
            || fun_echo_error "port ${port} is busy, apisix will not start"
    done

    docker run -d --name "${apisix_name}" \
        --restart always \
        --net host \
        -u root \
        --ulimit nofile=40000:40000 \
        -v "${E2E_STACK_HOME}/apisix/conf/config.yaml:/usr/local/apisix/conf/config.yaml" \
        "${apisix_image}" >/dev/null

    fun_wait_apisix 90 || fun_echo_error "the apisix admin api did not answer"
}

fun_stack_up_httpbin() {
    fun_echo_info "starting ${httpbin_name} (${httpbin_image})"
    fun_stack_rm "${httpbin_name}"
    # the image entrypoint is go-httpbin already, a second "go-httpbin" in the
    # arguments would stop the flag parsing and it would listen on 8080
    docker run -d --name "${httpbin_name}" \
        --restart always \
        --net host \
        --ulimit nofile=40000:40000 \
        "${httpbin_image}" -port 9991 >/dev/null

    fun_wait_http "http://127.0.0.1:9991/get" 60 \
        || fun_echo_error "go-httpbin did not answer"
}

fun_stack_up_silo() {
    fun_echo_info "starting ${silo_name} (${silo_image})"

    # an empty data dir, so the bucket and the object below are always created
    # the same way
    fun_stack_reset_dir "${E2E_STACK_HOME}/silo/data"

    fun_stack_rm "${silo_name}"
    docker run -d --name "${silo_name}" \
        --restart always \
        --net host \
        -e "MINIO_ROOT_USER=minioadmin" \
        -e "MINIO_ROOT_PASSWORD=minioadmin" \
        -v "${E2E_STACK_HOME}/silo/data:/data" \
        "${silo_image}" server /data --address ":19000" --console-address ":19001" >/dev/null

    fun_wait_http "http://127.0.0.1:19000/minio/health/live" 60 \
        || fun_echo_error "silo did not become healthy"

    # bootstrap the bucket and the object the silo case reads back
    docker run -i --rm --net host --entrypoint '' "${silo_mc_image}" bash <<'EOF' >/dev/null 2>&1
mc alias set mysilo http://localhost:19000 minioadmin minioadmin;
mc mb mysilo/test 2>/dev/null || true;
mc anonymous set download mysilo/test;
mc cp --attr "content-type=text/plain" /etc/hosts mysilo/test/hello.txt;
EOF
}

fun_stack_up_echo() {
    fun_echo_info "starting ${echo_name} (${echo_image}) on port ${E2E_ECHO_PORT}"

    fun_stack_rm "${echo_name}"

    fun_wait_port_free "${E2E_ECHO_PORT}" 30 \
        || fun_echo_error "port ${E2E_ECHO_PORT} is busy, the echo server will not start"

    # socat echoes whatever it gets, the stream route case needs a server that
    # answers on a tcp port
    docker run -d --name "${echo_name}" \
        --restart always \
        --net host \
        "${echo_image}" \
        "TCP-LISTEN:${E2E_ECHO_PORT},fork,reuseaddr" "EXEC:/bin/cat" >/dev/null

    # the server is up when the port answers
    local waited=0
    while [ "${waited}" -lt 30 ]; do
        if fun_port_in_use "${E2E_ECHO_PORT}"; then
            return 0
        fi
        sleep 1; waited=$((waited + 1))
    done
    fun_echo_error "the echo server did not answer on port ${E2E_ECHO_PORT}"
    return 1
}

fun_stack_up_apisixweb() {
    if [ -z "${E2E_JAR}" ] || [ ! -f "${E2E_JAR}" ]; then
        fun_echo_error "no apisixWeb jar found, set E2E_JAR or build the project first"
        return 1
    fi

    fun_echo_info "starting apisixWeb (${E2E_JAR}) on port ${APISIXWEB_PORT}"
    mkdir -p "${E2E_LOG_DIR}"

    # a fresh project.home means a brand new h2 or sqlite file, so flyway
    # seeds the default admin account and the default apisix instance, every
    # run starts from the same state
    fun_stack_reset_dir "${E2E_STACK_HOME}/home"

    # the certificate renewal normally runs at 2 am, the suite wants to see it
    # work - the job is named, so its schedule can be changed
    nohup java -jar "${E2E_JAR}" \
        --server.port="${APISIXWEB_PORT}" \
        --project.home="${E2E_STACK_HOME}/home" \
        --jwt.secret="${E2E_JWT_SECRET}" \
        --solon.scheduling.job.cert-renew.cron="${E2E_CERT_RENEW_CRON}" \
        "${E2E_DB_JAVA_ARGS[@]}" \
        > "${E2E_LOG_DIR}/apisixweb.log" 2>&1 &

    E2E_APISIXWEB_PID=$!

    fun_wait_http "${APISIXWEB_URL}/" 120 \
        || fun_echo_error "apisixWeb did not start, see ${E2E_LOG_DIR}/apisixweb.log"
}


# ---------------------------------------------------------------------------
# lifecycle
# ---------------------------------------------------------------------------

fun_stack_up() {
    mkdir -p "${E2E_STACK_HOME}"
    mkdir -p "${E2E_LOG_DIR}"

    # the database comes first, the app needs it to start
    if ! fun_db_start; then
        fun_echo_error "the database of the leg did not come up"
        return 1
    fi

    fun_stack_up_etcd
    fun_stack_up_apisix
    fun_stack_up_httpbin
    fun_stack_up_echo
    if [ "${E2E_SKIP_SILO:-0}" != "1" ]; then
        fun_stack_up_silo
    fi

    if ! fun_stack_up_apisixweb; then
        fun_echo_error "apisixWeb did not start"
        return 1
    fi
}

fun_stack_down() {
    if [ -n "${E2E_APISIXWEB_PID}" ]; then
        kill "${E2E_APISIXWEB_PID}" >/dev/null 2>&1 || true
        wait "${E2E_APISIXWEB_PID}" 2>/dev/null || true
        E2E_APISIXWEB_PID=""
    fi

    if [ "${E2E_KEEP_STACK:-0}" = "1" ]; then
        fun_echo_warn "E2E_KEEP_STACK=1, leaving the containers running"
        return 0
    fi

    fun_stack_rm "${httpbin_name}"
    fun_stack_rm "${silo_name}"
    fun_stack_rm "${echo_name}"
    fun_stack_rm "${apisix_name}"
    fun_stack_rm "${etcd_name}"
    fun_db_stop

    # the ports are released a moment after the containers are gone, the next
    # run waits for them
    local port
    for port in ${APISIX_STACK_PORTS} ${E2E_ETCD_PORT} ${E2E_ETCD_PEER_PORT} ${E2E_ECHO_PORT}; do
        fun_wait_port_free "${port}" 30 >/dev/null 2>&1 || true
    done
}

fun_stack_dump_logs() {
    mkdir -p "${E2E_LOG_DIR}"

    fun_db_dump_logs

    fun_dump_container_log "${etcd_name}" "${E2E_LOG_DIR}/etcd.log"
    fun_dump_container_log "${apisix_name}" "${E2E_LOG_DIR}/apisix.log"
    fun_dump_container_log "${httpbin_name}" "${E2E_LOG_DIR}/httpbin.log"
    fun_dump_container_log "${silo_name}" "${E2E_LOG_DIR}/silo.log"
    fun_dump_container_log "${echo_name}" "${E2E_LOG_DIR}/echo.log"

    fun_echo_warn "logs written to ${E2E_LOG_DIR}"
}
