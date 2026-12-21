#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 15 - the ssl objects of apisix and the https data plane
#
# An ssl object is the certificate apisix serves on its ssl port. The client
# asks for it by name - the name of the host in the certificate has to be the
# name the client sends, apisix picks the certificate by that name.
#
# The case makes a certificate of its own, uploads it through the app and
# then talks to apisix over https: the request has to come back with the
# certificate of the ssl object, that is the proof that the whole way works.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="15-ssl"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

# the case puts resources into apisix, so the instance has to point at the
# apisix of the stack
if ! fun_ensure_instance; then
    fun_assert_fail "point the apisix instance at the stack"
    fun_assert_summary
    exit 1
fi

ssl_id="e2e-ssl-01"
ssl_domain="e2e.example.com"
ssl_port=9443
route_id="e2e-route-ssl"

work_dir="${E2E_TMP_DIR}/case-15"
mkdir -p "${work_dir}"
cert_file="${work_dir}/cert.pem"
key_file="${work_dir}/key.pem"

# the route does not name the ssl - apisix picks the certificate by the name
# the client asks for, the route only has to match the request
route_json='{
  "name": "e2e-route-ssl",
  "uri": "/e2e/ssl/*",
  "hosts": [ "e2e.example.com" ],
  "priority": 10,
  "status": 1,
  "plugins": {
    "proxy-rewrite": {
      "regex_uri": [ "^/e2e/ssl/?(.*)", "/$1" ]
    }
  },
  "upstream": {
    "type": "roundrobin",
    "pass_host": "pass",
    "scheme": "http",
    "nodes": [ { "host": "127.0.0.1", "port": 9991, "weight": 1 } ]
  }
}'


# --- clean up what an earlier run left behind --------------------------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_api_post_json "/api/ssl/del" "$(jq -nc --arg id "${ssl_id}" '{id:[$id]}')"


# --- a certificate of our own ------------------------------------------------
# openssl writes the certificate and the key of a self signed certificate,
# the name of the host has to be in the certificate itself - the client asks
# for it by name
if openssl req -x509 -newkey rsa:2048 -nodes -days 1 \
    -subj "/CN=${ssl_domain}" \
    -addext "subjectAltName=DNS:${ssl_domain}" \
    -keyout "${key_file}" -out "${cert_file}" >/dev/null 2>&1; then
    fun_assert_ok "openssl made the certificate"
else
    fun_assert_fail "openssl could not make the certificate"
fi

subject=$(openssl x509 -in "${cert_file}" -noout -subject 2>/dev/null || echo "")
fun_assert_contains "${subject}" "${ssl_domain}" "the certificate carries the name of the host"


# --- upload it through the app ------------------------------------------------
fun_api_post_multipart "/api/ssl/upload" \
    "certFile=@${cert_file}" \
    "keyFile=@${key_file}" \
    "id=${ssl_id}" \
    "snis=${ssl_domain}" \
    "type=server"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "uploading an ssl answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "uploading an ssl returns a successful result"


# --- the ssl reached apisix ---------------------------------------------------
fun_apisix_get "/ssls/${ssl_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the ssl is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.snis[0]" "${ssl_domain}" \
    "apisix stored the name of the certificate"
fun_assert_json_contains "${E2E_HTTP_BODY}" ".value.cert" "BEGIN CERTIFICATE" \
    "apisix stored the certificate itself"

# the admin api keeps the private key to itself
fun_assert_not_contains "${E2E_HTTP_BODY}" "PRIVATE KEY" \
    "the admin api does not hand out the key of the certificate"


# --- the ssl serves on the ssl port -------------------------------------------
# the handshake happens before the routing, so the certificate is served even
# without a route
served=$(echo | openssl s_client -connect "127.0.0.1:${ssl_port}" \
    -servername "${ssl_domain}" 2>/dev/null | openssl x509 -noout -subject 2>/dev/null || echo "")
fun_assert_contains "${served}" "${ssl_domain}" \
    "the ssl port serves the certificate of the ssl object"


# --- the ssl can be switched off and on ---------------------------------------
fun_api_post_json "/api/ssl/disable" "$(jq -nc --arg id "${ssl_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "disabling an ssl answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "disabling an ssl returns a successful result"

fun_apisix_get "/ssls/${ssl_id}"
fun_assert_json "${E2E_HTTP_BODY}" ".value.status" "0" "apisix switched the ssl off"

fun_api_post_json "/api/ssl/enable" "$(jq -nc --arg id "${ssl_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "enabling an ssl answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "enabling an ssl returns a successful result"

fun_apisix_get "/ssls/${ssl_id}"
fun_assert_json "${E2E_HTTP_BODY}" ".value.status" "1" "apisix switched the ssl on"


# --- the app knows the ssl ----------------------------------------------------
fun_api_get "/api/ssl?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the ssls answers 200"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "${ssl_id}" \
    "the new ssl is in the list"


# --- a route for the request --------------------------------------------------
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${route_id}" --arg raw "${route_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route of the ssl answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route returns a successful result"

fun_apisix_get "/routes/${route_id}"
fun_assert_json "${E2E_HTTP_BODY}" ".value.hosts[0]" "${ssl_domain}" \
    "apisix stored the host of the route"


# --- the https data plane ------------------------------------------------------
fun_wait_status_https "${ssl_domain}" "${ssl_port}" "/e2e/ssl/get" "200" 30

fun_proxy_get_https "${ssl_domain}" "${ssl_port}" "/e2e/ssl/get"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the ssl port serves the request"
fun_assert_json "${E2E_HTTP_BODY}" ".url | endswith(\"/get\")" "true" \
    "the upstream received the rewritten path"


# --- remove it again -----------------------------------------------------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the route answers 200"

fun_api_post_json "/api/ssl/del" "$(jq -nc --arg id "${ssl_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the ssl answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing the ssl returns a successful result"

fun_apisix_get "/ssls/${ssl_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the ssl is gone from the apisix admin api"

fun_apisix_get "/routes/${route_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the route of the ssl is gone from the apisix admin api"


fun_assert_summary
