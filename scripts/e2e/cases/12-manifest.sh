#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 12 - the manifests of the application
#
# A manifest is a yaml file the application keeps in its own database. When it
# is deployed, every block of the yaml is pushed into apisix - the kind of the
# block tells apisixWeb what kind of resource it is.
#
# The case writes a manifest with two blocks, deploys it and checks that the
# upstream and the route really reached apisix and that the proxy serves the
# route.
#
# The content of a manifest is a CLOB in h2 and sqlite and a TEXT in mysql
# and postgresql, and it is written and read back through the orm - that is
# the part a backend has to get right.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="12-manifest"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

# the case pushes resources into apisix, so the instance has to point at the
# apisix of the stack
if ! fun_ensure_instance; then
    fun_assert_fail "point the apisix instance at the stack"
    fun_assert_summary
    exit 1
fi

manifest_id="e2e-manifest-01"
manifest_title="e2e manifest"
upstream_id="e2e-manifest-upstream"
route_id="e2e-manifest-route"

# the yaml holds two blocks, the kind of a block tells apisixWeb what to do
# with it
manifest_content='kind: Upstream
id: e2e-manifest-upstream
name: e2e-manifest-upstream
type: roundrobin
scheme: http
nodes:
  - host: 127.0.0.1
    port: 9991
    weight: 1
---
kind: Route
id: e2e-manifest-route
name: e2e-manifest-route
uri: /e2e/manifest/*
plugins:
  proxy-rewrite:
    regex_uri:
      - "^/e2e/manifest/?(.*)"
      - "/$1"
upstream_id: e2e-manifest-upstream
'


# --- clean up what an earlier run left behind --------------------------------
fun_api_post_form_encoded "/api/manifest/del?id=${manifest_id}"
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_api_post_json "/api/upstream/del" "$(jq -nc --arg id "${upstream_id}" '{id:[$id]}')"


# --- write the manifest -----------------------------------------------------
fun_api_post_form_encoded "/api/manifest/add" \
    "id=${manifest_id}" \
    "title=${manifest_title}" \
    "content=${manifest_content}"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "adding a manifest answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "adding a manifest returns a successful result"


# --- read it back with a paged query ----------------------------------------
fun_api_get "/api/manifest?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the manifests answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "listing the manifests returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" ".data | type" "array" "listing the manifests returns a list"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "${manifest_id}" \
    "the new manifest is in the list"


# --- read it back by its id -------------------------------------------------
fun_api_get "/api/manifest/get?id=${manifest_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "reading a manifest answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data.id" "${manifest_id}" "the manifest keeps its id"
fun_assert_json "${E2E_HTTP_BODY}" ".data.title" "${manifest_title}" "the manifest keeps its title"

# the content is a CLOB in h2 and sqlite and a TEXT in mysql and postgresql,
# the whitespace at the end of it is cut off on both sides of the comparison
content_actual=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.data.content // ""' 2>/dev/null || echo "")
fun_assert_eq "$(fun_trim_end "${manifest_content}")" "$(fun_trim_end "${content_actual}")" \
    "the manifest keeps its content"


# --- deploy it --------------------------------------------------------------
fun_api_post_form_encoded "/api/manifest/deploy?id=${manifest_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "deploying a manifest answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "deploying a manifest returns a successful result"


# --- the resources reached apisix --------------------------------------------
fun_apisix_get "/upstreams/${upstream_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the upstream of the manifest reached apisix"
fun_assert_json "${E2E_HTTP_BODY}" ".value.nodes[0].port" "9991" \
    "apisix stored the node of the upstream"

fun_apisix_get "/routes/${route_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the route of the manifest reached apisix"
fun_assert_json "${E2E_HTTP_BODY}" ".value.uri" "/e2e/manifest/*" \
    "apisix stored the uri of the route"
fun_assert_json "${E2E_HTTP_BODY}" ".value.upstream_id" "${upstream_id}" \
    "the route points at the upstream of the manifest"


# --- the proxy serves the deployed route -------------------------------------
fun_wait_status "${APISIX_PROXY_URL}/e2e/manifest/get" "200" 30

fun_proxy_get "/e2e/manifest/get"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the proxy forwards the request to the upstream"
fun_assert_json "${E2E_HTTP_BODY}" ".url | endswith(\"/get\")" "true" \
    "the upstream received the rewritten path"


# --- remove it again --------------------------------------------------------
fun_api_post_form_encoded "/api/manifest/del?id=${manifest_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing a manifest answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing a manifest returns a successful result"

fun_api_get "/api/manifest/get?id=${manifest_id}"
fun_assert_json "${E2E_HTTP_BODY}" ".data.id" "null" "the manifest is gone"

fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_api_post_json "/api/upstream/del" "$(jq -nc --arg id "${upstream_id}" '{id:[$id]}')"

fun_apisix_get "/routes/${route_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the deployed route is gone from the apisix admin api"


fun_assert_summary
