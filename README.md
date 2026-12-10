# Customize the FineOPS login page

Use this guide to change the title, the picture, or both on the left side of the FineOPS sign-in form. To set the title, pass your own text to either script with `--text`. For example, `--text 'Analytics Portal'` displays **Analytics Portal** on the left panel of the sign-in form.

## Login page preview

| Before customization | After customization |
| --- | --- |
| [![Default login page with a blue dashboard background and the O&M platform title](docs/images/login-before.png)](docs/images/login-before.png) | [![Customized login page with a teal electronics background and the title “FineOPS Test Environment”](docs/images/login-after.png)](docs/images/login-after.png) |

This procedure covers Docker installations where Nginx serves FineOPS at `/ops` and the login page requests `/com/fr/web/resources/dist/login.min.css`. The image and configuration live in the FineOPS project on the host. The browser uses its current hostname and protocol, so the same configuration works over HTTP or HTTPS when both serve the same FineOPS routes.

The example on the right uses `--text 'FineOPS Test Environment'`. Choose your own title when you run the command below.

## Apply both changes with the script

Download [brand-login.sh](brand-login.sh) and the JPEG to the Linux Docker host. The Bash script runs offline with the local Docker CLI, standard Linux shell utilities and `flock` (util-linux). It requires no Python, package downloads or Git checkout on the server.

From the directory containing the script, supply the **running Nginx container name**, the **title**, and the **path to the JPEG on the host**. To find the container name, run `docker ps --format '{{.Names}}'`.

```bash
sudo bash brand-login.sh \
  --container 'your-fineops-nginx-container' \
  --text 'Analytics Portal' \
  --image '/path/to/login-background.jpg'
```

**Python alternative.** If the host already has Python 3.6+, download [brand-login.py](brand-login.py) and use `sudo python3 brand-login.py` with the same three arguments. Choose one script per update.

The script discovers the active configuration mount, backs up the previous rule and picture, tests Nginx, and requests a reload. It can update an existing title and JPEG rule in the format shown below. Run the same command with new values to update the page again. Use a JPEG around **900 × 760 pixels** and keep the center clear for the title and icon.

Keep the printed **Rule**, **Image**, and **Backup** paths for [rollback](#roll-back). Open the login page with the browser cache disabled to check the result. If the title appears over a blank panel, check the image request in Developer Tools and follow the [HTTP 403 troubleshooting steps](#if-the-picture-returns-http-403) if needed. For a title-only or picture-only change, use the manual instructions below.

## Where to make each change

| What you want to change | Where to change it |
| --- | --- |
| Docker container used by the commands | Set `ctr` in step 1 to the running **Nginx** container name. |
| FineOPS project directory | Step 1 reads the active host directory into `conf` from the container mount. A typical value is `/opt/FineOPS/fanruan_<project-id>/nginx/conf`. |
| Visible login title | **Bash or Python:** enter your title after `--text`. **Manual setup:** edit the quoted `content:` value in the `::after` rule in step 3. |
| Background picture | Put a JPEG at `$conf/branding/login-bg.jpg`. Replace that file whenever the artwork changes. |
| Image crop and shading | In the `.dec-login-img-background` rule, `center / cover` controls the crop and `.22` in the gradient controls the dark overlay. |
| Public hostname | Use the address people normally visit in `site` for verification. The branding configuration contains no hostname or IP address. |

## 1. Identify the running installation

Run the shell commands in **Bash on the Docker host**, in a session with access to Docker and write access to the FineOPS project. Keep the same shell open for the steps below.

```bash
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Ports}}'
read -r -p 'FineOPS Nginx container name: ' ctr
conf=$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/usr/local/nginx/conf"}}{{.Source}}{{end}}{{end}}' "$ctr")
printf 'Host configuration directory: %s\n' "$conf"
```

Continue once `conf` shows the expected project and contains `nginx.conf` and `server/`. If it is empty, inspect the mounts with `docker inspect --format '{{json .Mounts}}' "$ctr"` and identify how that installation supplies its Nginx configuration.

```bash
ngx=(docker exec "$ctr" /usr/local/nginx/sbin/nginx)
"${ngx[@]}" -T 2>&1 | grep -F 'include /usr/local/nginx/conf/server/*.conf'
grep -RInF 'login' "$conf/server" || true
```

Confirm the include is in the server block serving the login page. Open that page, then open the browser's **Developer Tools → Network**, reload, and filter for `login.min.css`. The example below matches a request beginning with `/ops/decision/file?path=/com/fr/web/resources/dist/login.min.css`. If the context path or parameter order differs, adapt the match and URLs to the actual request. In **Elements**, confirm the title is inside `.dec-login-left-color .dec-font-weight-bold` and the picture uses `.dec-login-img-background`.

**Already branded?** If the search shows an existing login customization, open that file. For a title change, edit its `content:` value. For a picture change, follow its `alias` to the corresponding file under the host mount. Use the existing rule filename in step 2 and preserve any unrelated directives. When both rules already exist, you can skip installing the example in step 3.

## 2. Back up the current files and prepare the picture

Use the existing branding rule filename if you found one. For a first installation, keep the example filename.

```bash
rule="$conf/server/fineops_login_branding.conf"
image="$conf/branding/login-bg.jpg"
backup=$(mktemp -d "$conf/.login-branding-backup.XXXXXXXX")
printf 'Keep this backup path for rollback: %s\n' "$backup"
if [[ -f "$rule" ]]; then cp -p -- "$rule" "$backup/rule.conf"; fi
if [[ -f "$image" ]]; then cp -p -- "$image" "$backup/login-bg.jpg"; fi
```

For a custom background, **export a JPEG** in your image editor. The panel in the example layout measures about **450 × 380 CSS pixels**. **900 × 760 pixels** (45:38) is a good starting size for a sharp image. Other sizes work with `cover`, which fills the panel and crops the edges. Keep the center quiet and dark enough for the white title and icon. The page draws the title separately. Renaming a PNG to `.jpg` does not convert it.

Place the exported image at `$conf/branding/login-bg.jpg`. The following commands take the path to a staged file on the host and report its detected format. Skip this block for text-only branding.

```bash
read -r -p 'Path to your exported JPEG: ' source_image
if [[ $(file -b --mime-type -- "$source_image") == image/jpeg ]]; then
    install -d -m 0755 -- "$conf/branding"
    install -m 0644 -- "$source_image" "$image"
else
    echo 'Export the source file as JPEG before continuing.'
fi
```

## 3. Set the title and background

Open `"$rule"` in your editor on the host. For a new installation, paste the Nginx configuration below. Change **Your site name** to your label. Spaces and Unicode letters work when the file is saved as UTF-8. For the inline CSS example, use a label without quotes, backslashes, or dollar signs.

- **Title only:** keep the first two CSS rules after `@import`. Omit the two background rules and the final JPEG `location`.
- **Picture only:** keep `@import`, the two background rules, and the JPEG `location`. Omit the two title rules.
- **Both:** use the full example.

When removing CSS rules, keep the closing `';` at the end of the Nginx `return` string. It is on its own line below.

```nginx
if ($request_uri ~ "^/ops/decision/file[?]path=/com/fr/web/resources/dist/login[.]min[.]css(&|$)") {
    rewrite ^ /__fineops_login_theme.css last;
}

location = /__fineops_login_theme.css {
    internal;
    default_type text/css;
    charset utf-8;
    expires -1;
    return 200 '@import url("/ops/decision/file?type=plain&parser=dynamic&path=/com/fr/web/resources/dist/login.min.css");
.dec-login-left-color .dec-font-weight-bold,
.dec-login-left-color .dec-font-weight-bold * { font-size: 0 !important; }
.dec-login-left-color .dec-font-weight-bold::after { content: "Your site name"; color: white; font: 700 20px/1.25 Arial, sans-serif; }
.dec-login-img-background { background: linear-gradient(rgba(0,0,0,.22), rgba(0,0,0,.22)), url("/ops/branding/login-bg.jpg") center / cover no-repeat !important; }
.dec-login-img-background .dec-login-left-color { background: transparent !important; }
';
}

location = /ops/branding/login-bg.jpg {
    alias /usr/local/nginx/conf/branding/login-bg.jpg;
    default_type image/jpeg;
    expires -1;
}
```

Keep the parameter order in `@import`. The browser first requests the URL with `path` first and receives the custom CSS. The import requests the vendor stylesheet with `type` first, which passes through to FineOPS. This preserves the form's original layout and avoids importing the custom CSS recursively.

## 4. Apply and verify

```bash
"${ngx[@]}" -t && "${ngx[@]}" -s reload
```

If the test fails, correct the reported file and line before reloading. A duplicate `location` usually means another included file already defines the branding route. For later **image-only replacements at the same path**, you can skip the reload.

Open the public login page in a private window or reload with the browser cache disabled. Check that the chosen label fits, the picture appears, and the sign-in fields are visible. To check the responses from the command line, enter the site's origin including `http://` or `https://`, without `/ops`.

```bash
read -r -p 'FineOPS origin: ' site
site=${site%/}
curl -fsS "$site/ops/decision/file?path=/com/fr/web/resources/dist/login.min.css&type=plain&parser=dynamic" | head -c 1000
curl -sS -o /dev/null -w '\nStock CSS: %{http_code} %{content_type}\n' \
  "$site/ops/decision/file?type=plain&parser=dynamic&path=/com/fr/web/resources/dist/login.min.css"
# Run this last check only when you configured a custom picture.
curl -sS -o /dev/null -w 'Picture: %{http_code} %{content_type}\n' "$site/ops/branding/login-bg.jpg"
```

The first response should start with the `@import` and contain your chosen rules. Expect `200 text/css` for the stock CSS and `200 image/jpeg` for a custom picture. If the command works but the page looks unchanged, compare the browser's requested hostname and full CSS URL with the ones you tested. After a FineOPS upgrade, recheck the stylesheet URL, selectors and active mount from step 1.

### If the picture returns HTTP 403

If you used the script, first set the shell variables: use step 1 for `ctr` and `conf`, then assign `image` and `backup` from the script output. Look in the Nginx error log (commonly under `$(dirname "$conf")/log` on the host) for the request to `login-bg.jpg`. If it says `open() ... failed (13: Permission denied)`, the worker needs read access to the JPEG and search (traverse) access to each directory on the **container** path. Inspect the host mount and the file first.

```bash
ls -ld -- "$conf" "$conf/branding" "$image"
docker top "$ctr" -eo pid,args | grep '[n]ginx: worker process'
```

For example, `branding/` can be `0755` and the JPEG `0644` while the mounted `conf/` remains `0750 root:root`. If the worker lacks traversal on **that directory**, the following Linux example grants only directory search to the worker's host filesystem UID. It requires the `acl` utilities. Use a worker PID from the preceding output.

```bash
read -r -p 'Nginx worker PID on the Docker host: ' worker_pid
worker_uid=$(awk '/^Uid:/ {print $5}' "/proc/$worker_pid/status")
if [[ $worker_uid =~ ^[1-9][0-9]*$ ]]; then
    getfacl -p -- "$conf" > "$backup/conf.acl" &&
        setfacl -m "u:$worker_uid:--x" -- "$conf"
fi
```

Repeat the picture URL check. If the log reports a different path, inspect the configured `alias` and active mount. A `404` usually warrants checking the filename and exact URL first.

## Roll back

For a script installation, initialize `ctr`, `conf` and `ngx` using step 1, then set `rule`, `image` and `backup` to the paths printed by the script. For a manual installation, use the values from step 2. Restore the saved files for the changes you made. Confirm that the backup directory exists and belongs to this change. If a file was absent before the change, remove only the file you added. For a text-only change, skip the image line.

```bash
([[ -n "$backup" && -d "$backup" && -f "$conf/nginx.conf" && "$rule" == "$conf/server/"* && "$(dirname -- "$image")" == "$conf/branding" ]] || exit 1
if [[ -f "$backup/rule.conf" ]]; then cp -p -- "$backup/rule.conf" "$rule"; else rm -f -- "$rule"; fi
if [[ -f "$backup/login-bg.jpg" ]]; then cp -p -- "$backup/login-bg.jpg" "$image"; else rm -f -- "$image"; fi
"${ngx[@]}" -t && "${ngx[@]}" -s reload
)
```

If you granted traversal in the troubleshooting step and no later ACL changes need preserving, restore the saved directory ACL with `setfacl --restore="$backup/conf.acl"`. Reload the page with the browser cache disabled and confirm the previous appearance.

## Verification scope

The login label and JPEG background were confirmed on a Docker-based FineOPS installation. The three configuration variants in this guide were also checked with Nginx 1.28.0 against a local test endpoint for the vendor stylesheet. The standalone Bash and Python scripts were exercised against a local Nginx 1.28.0 process with a simulated Docker CLI. Checks covered initial installation, title and JPEG updates, an existing branding rule, and restoration after a failed configuration test. The exact image route uses the Nginx [alias directive](https://nginx.org/en/docs/http/ngx_http_core_module.html#alias).
