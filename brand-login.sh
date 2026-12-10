#!/usr/bin/env bash
# Customize the FineOPS login page on the Linux Docker host.
set -euo pipefail

usage() {
    echo "Usage: bash brand-login.sh --container NAME --text 'Login title' --image /path/to/background.jpg"
}
fail() { printf 'Branding failed: %s\n' "$*" >&2; exit 1; }

container='' title='' source_image=''
while (( $# )); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --container|--text|--image)
            (( $# >= 2 )) || fail "Missing value for $1"
            case "$1" in
                --container) container=$2 ;;
                --text) title=$2 ;;
                --image) source_image=$2 ;;
            esac
            shift 2 ;;
        *) usage >&2; fail "Unknown argument: $1" ;;
    esac
done
[[ -n "$container" && -n "$source_image" ]] || { usage >&2; exit 1; }
[[ "$title" =~ [^[:space:]] && ! "$title" =~ [[:cntrl:]] ]] || fail 'Supply a non-empty, single-line title.'
[[ -f "$source_image" && -r "$source_image" ]] || fail "Cannot read JPEG: $source_image"
signature=$(od -An -tx1 -N3 < "$source_image" | tr -d '[:space:]')
[[ "$signature" == ffd8ff ]] || fail 'Export the image as JPEG.'
command -v flock >/dev/null || fail "This script needs the Linux flock utility. The README also includes manual steps."

docker_cli=(docker --host unix:///var/run/docker.sock)
inspect_format='{{if .State.Running}}{{.Id}}{{println}}{{range .Mounts}}{{if and (eq .Type "bind") (eq .Destination "/usr/local/nginx/conf")}}{{.Source}}{{end}}{{end}}{{end}}'
info=$("${docker_cli[@]}" inspect --type container --format "$inspect_format" -- "$container")
[[ "$info" == *$'\n/'* ]] || fail 'Expected a running container with /usr/local/nginx/conf bind-mounted.'
container_id=${info%%$'\n'*}
conf=${info#*$'\n'}
server="$conf/server"
branding="$conf/branding"
[[ -d "$server" && ! -L "$server" && ! -L "$branding" ]] || fail "Check the directories under $conf."
exec 9< "$conf"
flock -x 9
ngx=("${docker_cli[@]}" exec "$container_id" /usr/local/nginx/sbin/nginx)
# Consume all output so pipefail preserves the actual Nginx exit status.
"${ngx[@]}" -T | grep -E '^[[:space:]]*include[[:space:]]+/usr/local/nginx/conf/server/\*\.conf[[:space:]]*;' >/dev/null ||
    fail 'Cannot validate the active server/*.conf include.'

rule="$server/fineops_login_branding.conf"
existing=''
shopt -s nullglob
for path in "$server"/*.conf; do
    [[ -f "$path" && -r "$path" ]] || fail "Cannot read $path"
    if grep -Fq -e '/com/fr/web/resources/dist/login.min.css' -e '/ops/branding/' "$path"; then
        [[ -z "$existing" ]] || fail "Multiple branding rules: $existing and $path"
        existing=$path
    fi
done
if [[ -n "$existing" ]]; then
    rule=$existing
else
    [[ ! -e "$rule" ]] || fail "An unrelated rule already exists at $rule"
fi
[[ ! -L "$rule" ]] || fail "Inspect the symbolic link at $rule."

backup=$(mktemp -d "$conf/.login-branding-backup.XXXXXXXX")
template="$backup/template.tmp"
stage_rule='' stage_image='' image='' rule_changed=0 image_changed=0
# Staging files are on the same filesystem as their targets. Backups stay after exit.
restore() {
    local saved=$1 target=$2 tmp
    if [[ -f "$saved" ]]; then
        tmp=$(mktemp "${target%/*}/.login-restore.XXXXXXXX") &&
            cp -a -- "$saved" "$tmp" && mv -f -- "$tmp" "$target"
    else
        rm -f -- "$target"
    fi
}
cleanup() {
    local status=$?
    trap - EXIT
    trap '' HUP INT TERM
    if (( status != 0 )); then
        if (( rule_changed )); then restore "$backup/rule.conf" "$rule" || echo "Restore $rule from $backup" >&2; fi
        if (( image_changed )); then restore "$backup/login-bg.jpg" "$image" || echo "Restore $image from $backup" >&2; fi
    fi
    [[ -z "$stage_rule" ]] || rm -f -- "$stage_rule"
    [[ -z "$stage_image" ]] || rm -f -- "$stage_image"
    rm -f -- "$template"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ -n "$existing" ]]; then
    cp -a -- "$rule" "$backup/rule.conf"
    cp -- "$rule" "$template"
else
    cat > "$template" <<'NGINX'
if ($request_uri ~ "^/ops/decision/file[?]path=/com/fr/web/resources/dist/login[.]min[.]css(&|$)") {
    rewrite ^ /__fineops_login_theme.css last;
}

location = /__fineops_login_theme.css {
    internal;
    default_type text/css;
    charset utf-8;
    expires -1;
    return 200 '@import url("/ops/decision/file?type=plain&parser=dynamic&path=/com/fr/web/resources/dist/login.min.css");
.dec-login-left-color .dec-font-weight-bold, .dec-login-left-color .dec-font-weight-bold * { font-size: 0 !important; }
.dec-login-left-color .dec-font-weight-bold::after { content: "Your site name"; color: white; font: 700 20px/1.25 Arial, sans-serif; }
.dec-login-img-background { background: linear-gradient(rgba(0,0,0,.22),rgba(0,0,0,.22)), url("/ops/branding/login-bg.jpg") center / cover no-repeat !important; }
.dec-login-img-background .dec-login-left-color { background: transparent !important; }
';
}

location = /ops/branding/login-bg.jpg {
    alias /usr/local/nginx/conf/branding/login-bg.jpg;
    default_type image/jpeg;
    expires -1;
}
NGINX
fi
# Reuse the image filename from older FineOPS branding rules.
filename=$(sed -nE 's|^[[:space:]]*alias[[:space:]]+/usr/local/nginx/conf/branding/([[:alnum:]_.-]+\.jpg)[[:space:]]*;[[:space:]]*$|\1|p' "$template")
[[ -n "$filename" && "$filename" != *$'\n'* ]] &&
    grep -Fq "location = /ops/branding/$filename {" "$template" &&
    grep -Fq "url(\"/ops/branding/$filename\")" "$template" &&
    grep -Fq '/com/fr/web/resources/dist/login.min.css' "$template" ||
    fail "Cannot identify one login stylesheet and JPEG route in $rule. See the manual setup."
image="$branding/$filename"
[[ ! -L "$image" && ( ! -e "$image" || -f "$image" ) ]] || fail "Inspect the image destination: $image"
printf 'Rule: %s\nImage: %s\nBackup: %s\n' "$rule" "$image" "$backup"

stage_rule=$(mktemp "$server/.login-rule.XXXXXXXX")
if [[ -n "$existing" ]]; then cp -a -- "$rule" "$stage_rule"; else chmod 0644 "$stage_rule"; fi
# Use CSS hex escapes for characters interpreted by Nginx or CSS. ENVIRON
# preserves literal backslashes; concatenation avoids awk replacement syntax.
BRANDING_TITLE="$title" awk '
BEGIN {
    title = ENVIRON["BRANDING_TITLE"]
    esc["\""] = "22"; esc["\047"] = "27"; esc["$"] = "24"; esc["\\"] = "5c"
    for (i = 1; i <= length(title); i++) {
        c = substr(title, i, 1)
        label = label ((c in esc) ? "\\\\" esc[c] " " : c)
    }
}
match($0, /\.dec-login-left-color[[:space:]]+\.dec-font-weight-bold::after[[:space:]]*\{[[:space:]]*content:[[:space:]]*"[^"]*"/) {
    prefix = substr($0, 1, RSTART-1)
    selector = substr($0, RSTART, RLENGTH)
    $0 = prefix substr(selector, 1, index(selector, "\"")) label "\"" substr($0, RSTART+RLENGTH)
    matches++
}
{ print }
END { if (matches != 1) exit 1 }
' "$template" > "$stage_rule" || fail "Expected a single login title rule in $rule."

if [[ ! -d "$branding" ]]; then install -d -m 0755 -- "$branding"; fi
if [[ -f "$image" ]]; then cp -a -- "$image" "$backup/login-bg.jpg"; fi
stage_image=$(mktemp "$branding/.login-image.XXXXXXXX")
install -m 0644 -- "$source_image" "$stage_image"
image_changed=1
mv -f -- "$stage_image" "$image"
rule_changed=1
mv -f -- "$stage_rule" "$rule"
"${ngx[@]}" -t
"${ngx[@]}" -s reload
printf 'Reload requested. Check the login page with browser caching disabled.\n'
