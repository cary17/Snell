#!/usr/bin/env bash
# Fixture globals are consumed by the sourced installer functions.
# shellcheck disable=SC2034
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../Snell.sh
SNELL_SOURCE_ONLY=1 source "$root/Snell.sh"

[[ "$(printf '%s\n' 6.0.0rc2 6.0.0 6.0.0rc10 6.0.0b4 | sort_snell_versions)" == $'6.0.0b4\n6.0.0rc2\n6.0.0rc10\n6.0.0' ]]
[[ "$(printf '%s\n' 6.0.0 6.0.0-rc1 | sort_snell_versions | tail -n 1)" == 6.0.0 ]]

(
    boundary=$(printf '%0256d' 0)
    is_valid_dns ''
    is_valid_dns '1.1.1.1, 2606:4700:4700::1111'
    is_valid_dns "$boundary"
    if is_valid_dns "${boundary}0"; then exit 1; fi

    command_exists() { [[ "$1" == netstat ]]; }
    netstat() {
        [[ "$*" == -lntu ]] || return 1
        printf '%s\n' 'tcp 0 0 0.0.0.0:32000 0.0.0.0:* LISTEN' 'udp 0 0 0.0.0.0:32001 0.0.0.0:*'
    }
    port_in_use 32000
    port_in_use 32001
    if port_in_use 32002; then exit 1; fi

    port_in_use() { (($1 <= 42767)); }
    port=$(RANDOM=42; random_port)
    ((port > 42767 && port <= 65535))
)

# Bridge networking must retain UDP for Snell v5 QUIC, not only TCP.
bridge_compose=$(render_compose ghcr.io/fixture/snell:v5.0.1 bridge 32000)
grep -Fxq '      - "${LISTEN}:${LISTEN}/tcp"' <<< "$bridge_compose"
grep -Fxq '      - "${LISTEN}:${LISTEN}/udp"' <<< "$bridge_compose"
host_compose=$(render_compose ghcr.io/fixture/snell:v5.0.1 host 32000)
grep -Fxq '    network_mode: host' <<< "$host_compose"
if grep -q '^    ports:' <<< "$host_compose"; then exit 1; fi

# Management commands must never execute when an unsupported dry-run is requested.
for action in update uninstall start stop restart; do
    (
        update_snell() { echo unexpected-operation; return 99; }
        uninstall_snell() { echo unexpected-operation; return 99; }
        manage_service() { echo unexpected-operation; return 99; }
        status=0
        agent_main "--agent-$action" --yes --dry-run >/dev/null 2>&1 || status=$?
        [[ "$status" == 2 ]]
    )
done

(
    NONINTERACTIVE=1 CLI_DRY_RUN=1 CLI_YES=1
    get_mode() { echo docker; }
    port_in_use() { return 1; }
    docker_config_defaults() {
        cfg_image=ghcr.io/fixture/snell:v6.0.0rc
        cfg_tag=v6.0.0rc cfg_network=host
        cfg_default_port=32000 cfg_default_psk=AgentTestPsk16._-abcdef
        cfg_default_ipv6=true cfg_default_pref=prefer-ipv6
        cfg_default_dns='' cfg_default_egress='' cfg_default_obfs=''
        cfg_default_host='' cfg_default_mode=default cfg_default_loglevel=''
    }
    unset cfg_effective_version
    result=$(agent_reconfigure)
    grep -Fxq 'IPV6=true' <<< "$result"
    grep -Fxq 'DNS_IP_PREFERENCE=prefer-ipv6' <<< "$result"
)

(
    port_in_use() { return 0; }
    has_native_install() { return 0; }
    native_listens_on_port() { return 1; }
    if check_config_port native 32000 >/dev/null 2>&1; then exit 1; fi
    native_listens_on_port() { return 0; }
    check_config_port native 32000
    has_docker_install() { return 1; }
    NONINTERACTIVE=1 CLI_METHOD=docker CLI_VERSION=v5.0.1
    CLI_PORT=32000 CLI_PSK=AgentTestPsk16._-abcdef
    if collect_config docker v5.0.1 host >/dev/null 2>&1; then exit 1; fi
)

(
    systemd_usable() { return 0; }
    systemctl() { [[ "$1" != show ]] || echo 123; }
    ss() { echo 'LISTEN 0 128 0.0.0.0:32000 0.0.0.0:* users:(("other",pid=456,fd=3))'; }
    if native_listens_on_port 32000; then exit 1; fi
    ss() { echo 'LISTEN 0 128 0.0.0.0:32000 0.0.0.0:* users:(("snell",pid=123,fd=3))'; }
    native_listens_on_port 32000
    sleep() { :; }
    systemctl() { return 1; }
    if wait_for_native 32000; then exit 1; fi
)

(
    attempts=$(mktemp)
    trap 'rm -f "$attempts"' EXIT
    printf '0\n' > "$attempts"
    curl() {
        local count
        count=$(< "$attempts")
        printf '%s\n' "$((count + 1))" > "$attempts"
        ((count > 0)) || return 22
        printf '%s\n' 'snell-server-v6.0.0rc10-linux-amd64.zip' 'snell-server-v6.0.0-linux-amd64.zip'
    }
    sleep() { :; }
    [[ "$(get_latest_version)" == 6.0.0 ]]
    [[ "$(< "$attempts")" == 2 ]]
)

# Run the actual publication script, replacing only network and registry commands.
(
    registry_calls=$(mktemp)
    export registry_calls
    trap 'rm -f "$registry_calls"' EXIT
    curl() {
        [[ "${FAIL_LOOKUP:-0}" != 1 ]] || return 22
        printf '%s\n' 'snell-server-v5.0.0-linux-amd64.zip' 'snell-server-v5.0.1-linux-amd64.zip' \
            'snell-server-v6.0.0rc10-linux-amd64.zip' 'snell-server-v6.0.0-linux-amd64.zip'
    }
    docker() {
        printf '%s\n' "$*" >> "$registry_calls"
        if [[ "$*" == *'imagetools inspect'* ]]; then
            [[ "${MISSING_CANDIDATE:-0}" != 1 ]] || return 1
            [[ "$*" != *'docker.io/'* || "${DOCKERHUB_MISSING:-0}" != 1 ]] || return 1
            if [[ "$*" != *'docker.io/'* && "${GHCR_MISMATCH:-0}" == 1 ]] || \
                [[ "$*" == *'docker.io/'* && "${DOCKERHUB_MISMATCH:-0}" == 1 ]]; then
                printf 'sha256:%064d\n' 1
            else
                printf '%s\n' "$IMAGE_DIGEST"
            fi
        fi
    }
    sleep() { :; }
    export -f curl docker sleep
    export GHCR_OWNER=fixture DOCKER_HUB_USERNAME=fixture
    IMAGE_DIGEST="sha256:$(printf '%064d' 0)"
    export IMAGE_DIGEST
    write_count() {
        if grep -Fq 'buildx imagetools create' "$registry_calls"; then
            grep -Fc 'buildx imagetools create' "$registry_calls"
        else
            printf '0\n'
        fi
    }
    assert_tag() {
        grep -Fq -- "--tag $1 " "$registry_calls"
    }
    assert_no_tag() {
        if grep -Fq -- "--tag $1 " "$registry_calls"; then
            echo "Unexpected formal tag: $1" >&2
            exit 1
        fi
    }
    assert_no_writes() {
        [[ "$(write_count)" == 0 ]]
    }
    run_publish() {
        : > "$registry_calls"
        VERSION=$1 bash "$root/scripts/publish-tags.sh" >/dev/null
    }

    # v3 is absent from the current official page; records/backups still decide its rolling tag.
    run_publish v3.0.1
    [[ "$(write_count)" == 2 ]]
    assert_tag ghcr.io/fixture/snell:v3.0.1
    assert_tag ghcr.io/fixture/snell:v3
    assert_tag docker.io/fixture/snell:v3.0.1
    assert_tag docker.io/fixture/snell:v3

    run_publish v5.0.0
    [[ "$(write_count)" == 2 ]]
    assert_tag ghcr.io/fixture/snell:v5.0.0
    assert_tag docker.io/fixture/snell:v5.0.0
    assert_no_tag ghcr.io/fixture/snell:v5
    assert_no_tag ghcr.io/fixture/snell:latest
    assert_no_tag docker.io/fixture/snell:v5
    assert_no_tag docker.io/fixture/snell:latest

    run_publish v5.0.1
    [[ "$(write_count)" == 2 ]]
    assert_tag ghcr.io/fixture/snell:v5.0.1
    assert_tag ghcr.io/fixture/snell:v5
    assert_tag docker.io/fixture/snell:v5.0.1
    assert_tag docker.io/fixture/snell:v5
    assert_no_tag ghcr.io/fixture/snell:latest

    run_publish v6.0.0
    [[ "$(write_count)" == 2 ]]
    for repository in ghcr.io/fixture/snell docker.io/fixture/snell; do
        assert_tag "$repository:v6.0.0"
        assert_tag "$repository:v6"
        assert_tag "$repository:latest"
    done

    : > "$registry_calls"
    VERSION=v6.0.0 DOCKER_HUB_USERNAME='' bash "$root/scripts/publish-tags.sh" >/dev/null
    [[ "$(write_count)" == 1 ]]
    assert_tag ghcr.io/fixture/snell:v6.0.0
    assert_tag ghcr.io/fixture/snell:v6
    assert_tag ghcr.io/fixture/snell:latest
    if grep -Fq 'docker.io/fixture/snell' "$registry_calls"; then
        echo "Docker Hub was used while disabled" >&2
        exit 1
    fi

    for scenario in invalid-input failed-lookup missing-candidate ghcr-mismatch dockerhub-missing dockerhub-mismatch; do
        : > "$registry_calls"
        status=0
        case "$scenario" in
            invalid-input) VERSION=v6.0.0 IMAGE_DIGEST=invalid bash "$root/scripts/publish-tags.sh" >/dev/null 2>&1 || status=$? ;;
            failed-lookup) VERSION=v6.0.0 FAIL_LOOKUP=1 bash "$root/scripts/publish-tags.sh" >/dev/null 2>&1 || status=$? ;;
            missing-candidate) VERSION=v6.0.0 MISSING_CANDIDATE=1 bash "$root/scripts/publish-tags.sh" >/dev/null 2>&1 || status=$? ;;
            ghcr-mismatch) VERSION=v6.0.0 GHCR_MISMATCH=1 bash "$root/scripts/publish-tags.sh" >/dev/null 2>&1 || status=$? ;;
            dockerhub-missing) VERSION=v6.0.0 DOCKERHUB_MISSING=1 bash "$root/scripts/publish-tags.sh" >/dev/null 2>&1 || status=$? ;;
            dockerhub-mismatch) VERSION=v6.0.0 DOCKERHUB_MISMATCH=1 bash "$root/scripts/publish-tags.sh" >/dev/null 2>&1 || status=$? ;;
        esac
        [[ "$status" == 1 ]]
        assert_no_writes
    done
)

SNELL_ENTRYPOINT_TEST_MODE=1 sh -ec '
    . "$1"
    for value in "" "32000," ",32000" "32000,,32001" "999.999.999.999:32000" \
        "[:::]:32000" "[1:2:3:4:5:6:7:8:9]:32000" "[1:2:3]:32000" "[1::2::3]:32000" "65536"; do
        if validate_listen_input "$value"; then echo "Accepted invalid LISTEN=$value" >&2; exit 1; fi
    done
    for value in 10000 65535 "[::]:32000" "[::1]:32000" "[1:2:3:4:5:6:7:8]:32000" \
        "32000,127.0.0.1:32001"; do
        validate_listen_input "$value" || exit 1
    done
    [ "$(parse_listen 6 "32000,127.0.0.1:32001")" = "0.0.0.0:32000, [::]:32000, 127.0.0.1:32001" ]
    legacy=$(parse_listen 5 "32000,32001" 2>&1)
    case "$legacy" in Warning:*":::32000") ;; *) exit 1 ;; esac
    boundary=$(printf "%0256d" 0)
    validate_dns "$boundary"
    if validate_dns "${boundary}0"; then exit 1; fi
' _ "$root/entrypoint.sh"

status=0
result=$(bash "$root/download-snell.sh" 2>&1) || status=$?
[[ "$status" == 1 ]]
grep -q '用法:' <<< "$result"
if [[ "$result" == *'unbound variable'* ]]; then exit 1; fi
(
    fixture=$(mktemp -d)
    trap 'rm -rf "$fixture"' EXIT
    cd "$fixture"
    dir=Version/v5.0.1
    archive="$dir/snell-server-v5.0.1-linux-amd64.zip"
    mkdir -p "$dir"
    cp "$root/$archive" "$archive"
    printf 'not an archive\n' > "$dir/snell-server-v5.0.1-linux-i386.zip"
    wget() { return 1; }
    export -f wget
    result=$(bash "$root/download-snell.sh" v5.0.1 2>&1)
    grep -Fxq "  3. 暂存通过 ZIP 校验的归档: git add -f -- $archive" <<< "$result"
)
printf 'test_regressions.sh: passed\n'
