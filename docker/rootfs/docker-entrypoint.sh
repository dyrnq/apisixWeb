#!/usr/bin/env bash
set -eo pipefail



_main() {
touch /etc/s6-overlay/user-bundles.d/user/contents.d/apisixweb
exec /init
}

_main "$@"
