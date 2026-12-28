#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 17 - the resources of apisix the app writes as a whole
#
# Four kinds of resources are not a route and not a service: the protos, the
# credentials of a consumer, the consumer groups and the secrets.
#
# They all have a thing in common - the app writes them and apisix keeps
# them, so the case checks both sides: what the app answered and what the
# admin api holds.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="17-resources"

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

proto_id="e2e-proto-01"
credential_consumer="e2e-cred-consumer"
credential_id="e2e-cred-01"
group_id="e2e-group-01"
secret_id="vault/e2e-secret-01"

proto_content='syntax = "proto3";

package e2e;

message Request {
  string name = 1;
}
'

proto_json=$(jq -nc --arg id "${proto_id}" --arg content "${proto_content}" '{id:$id, content:$content}')

consumer_json='{
  "username": "e2e-cred-consumer",
  "desc": "the consumer of the credential"
}'

credential_json='{
  "id": "e2e-cred-01",
  "name": "e2e-cred",
  "plugins": {
    "basic-auth": {
      "username": "e2e-user",
      "password": "e2e-pass"
    }
  }
}'

group_json='{
  "id": "e2e-group-01",
  "desc": "e2e consumer group",
  "plugins": {}
}'

secret_json='{
  "uri": "http://127.0.0.1:8200",
  "prefix": "/apisix",
  "token": "e2e-token"
}'


# --- clean up what an earlier run left behind --------------------------------
fun_api_post_json "/api/proto/del" "$(jq -nc --arg id "${proto_id}" '{id:[$id]}')"
fun_api_post_json "/api/credential/del" \
    "$(jq -nc --arg id "${credential_consumer}/${credential_id}" '{id:[$id]}')"
fun_api_post_json "/api/consumerGroup/del" "$(jq -nc --arg id "${group_id}" '{id:[$id]}')"
fun_api_post_json "/api/secret/del" "$(jq -nc --arg id "${secret_id}" '{id:[$id]}')"
fun_api_post_json "/api/consumer/del" "$(jq -nc --arg id "${credential_consumer}" '{id:[$id]}')"


# --- the proto ----------------------------------------------------------------
fun_api_post_json "/api/proto/put" \
    "$(jq -nc --arg id "${proto_id}" --arg raw "${proto_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting a proto answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "putting a proto returns a successful result"

fun_apisix_get "/protos/${proto_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the proto is known to the apisix admin api"
fun_assert_json_contains "${E2E_HTTP_BODY}" ".value.content" "syntax = \"proto3\"" \
    "apisix stored the content of the proto"

fun_api_get "/api/proto?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the protos answers 200"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "${proto_id}" \
    "the new proto is in the list"


# --- the credential of a consumer ---------------------------------------------
# a credential lives below a consumer, so the consumer has to be there first
fun_api_post_json "/api/consumer/put" \
    "$(jq -nc --arg id "${credential_consumer}" --arg raw "${consumer_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting the consumer of the credential answers 200"

fun_api_post_json "/api/credential/put" \
    "$(jq -nc --arg username "${credential_consumer}" --arg id "${credential_id}" \
        --arg raw "${credential_json}" '{username:$username, id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting a credential answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "putting a credential returns a successful result"

fun_apisix_get "/consumers/${credential_consumer}/credentials/${credential_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the credential is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.plugins[\"basic-auth\"].username" "e2e-user" \
    "apisix stored the plugin of the credential"

fun_api_get "/api/credential?username=${credential_consumer}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the credentials answers 200"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "${credential_id}" \
    "the new credential is in the list"


# --- the consumer group -------------------------------------------------------
fun_api_post_json "/api/consumerGroup/put" \
    "$(jq -nc --arg id "${group_id}" --arg raw "${group_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting a consumer group answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "putting a consumer group returns a successful result"

fun_apisix_get "/consumer_groups/${group_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the consumer group is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.desc" "e2e consumer group" \
    "apisix stored the description of the consumer group"

fun_api_get "/api/consumerGroup?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the consumer groups answers 200"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "${group_id}" \
    "the new consumer group is in the list"


# --- the secret ---------------------------------------------------------------
# the id of a secret carries the manager of the secret, apisix keeps the
# secrets of every manager apart
fun_api_post_json "/api/secret/put" \
    "$(jq -nc --arg id "${secret_id}" --arg raw "${secret_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting a secret answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "putting a secret returns a successful result"

fun_apisix_get "/secrets/vault/e2e-secret-01"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the secret is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.prefix" "/apisix" \
    "apisix stored the prefix of the secret"

fun_api_get "/api/secret?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the secrets answers 200"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "e2e-secret-01" \
    "the new secret is in the list"


# --- remove them all again ----------------------------------------------------
fun_api_post_json "/api/proto/del" "$(jq -nc --arg id "${proto_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the proto answers 200"

fun_api_post_json "/api/credential/del" \
    "$(jq -nc --arg id "${credential_consumer}/${credential_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the credential answers 200"

fun_api_post_json "/api/consumerGroup/del" "$(jq -nc --arg id "${group_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the consumer group answers 200"

fun_api_post_json "/api/secret/del" "$(jq -nc --arg id "${secret_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the secret answers 200"

fun_api_post_json "/api/consumer/del" "$(jq -nc --arg id "${credential_consumer}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the consumer of the credential answers 200"

fun_apisix_get "/protos/${proto_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the proto is gone from the apisix admin api"

fun_apisix_get "/consumer_groups/${group_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the consumer group is gone from the apisix admin api"

fun_apisix_get "/secrets/vault/e2e-secret-01"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the secret is gone from the apisix admin api"

fun_apisix_get "/consumers/${credential_consumer}/credentials/${credential_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the credential is gone from the apisix admin api"


fun_assert_summary
