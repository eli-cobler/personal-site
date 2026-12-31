# Personal site

A one-page site served by nginx in a small Docker container.

## Before you build

1. Open `site/index.html` and replace the remaining placeholders:
   - `Your Name` (it appears twice: once in the page `<title>`, once as the name heading that types itself out)
   - `you@example.com` (email link)
   - `https://www.linkedin.com/in/your-profile` (LinkedIn link)
2. Put your résumé in the `site/` folder and name it `resume.pdf`.
3. To change the photo later, replace `site/photo.jpg` with a new image of the same name (or update the
   `src="photo.jpg"` in `index.html` if you use a different filename or format, like `.png`).

## Run it locally (for testing)

```
docker build -t personal-site .
docker run -d --name personal-site -p 8080:8080 personal-site
```

Then open http://localhost:8080. After changing anything in `site/` — including swapping the photo
or résumé — remove the old container and run both commands again:

```
docker rm -f personal-site
```

`docker-compose.yml` is for the server, not local testing: it pulls the published image from
Docker Hub instead of building from this folder.

## Building for multiple CPU architectures (e.g. Apple Silicon + x86 servers)

A build made on an Apple Silicon (ARM64) Mac only runs on ARM64 machines by default. To produce an
image that runs on both ARM64 and x86_64 (amd64) machines, use Docker's `buildx` tool. No changes
to the Dockerfile are needed — this site has no architecture-specific dependencies.

1. **Check buildx is available:**
   ```
   docker buildx version
   ```
   Recent Docker Desktop versions include it by default.

2. **Create and switch to a multi-platform builder (one-time setup):**
   ```
   docker buildx create --name multiplat --use
   docker buildx inspect --bootstrap
   ```
   `--bootstrap` starts the builder and sets up emulation so an ARM Mac can also produce amd64 layers.

3. **Log in to a registry** (Docker Hub, GHCR, etc.) if you haven't already:
   ```
   docker login
   ```

4. **Build for both platforms and push in one command:**
   ```
   docker buildx build --builder multiplat --platform linux/amd64,linux/arm64 -t wavedalpaca/personal-site:latest --push .
   ```
   `--builder multiplat` matters: Docker Desktop's default builder (`desktop-linux`) can't do
   multi-platform builds and fails with "Multi-platform build is not supported for the docker
   driver". Naming the builder works even if Docker Desktop switches its default back.

   The trailing `.` (the build context, meaning "this folder") is required — leaving it off is what
   causes the `requires 1 argument` error. Run this from inside the `personal-site` folder, where the
   `Dockerfile` lives.

   Multi-platform builds must be pushed to a registry with `--push`; buildx can't load a multi-platform
   image straight into your local Docker. To just test the amd64 build locally on your Mac without
   pushing anywhere, build one platform at a time instead:
   ```
   docker buildx build --platform linux/amd64 -t personal-site:amd64 --load .
   ```

5. **Deploy it** on the server — see the Cloudflare Tunnel section below for first-time setup and
   for updating.

## Put it online with a domain, via Cloudflare Tunnel

`docker-compose.yml` runs two containers on the server: `site` (this website, pulled from
Docker Hub as `wavedalpaca/personal-site:latest`) and `cloudflared`. Cloudflared makes an
outbound-only connection from your server to Cloudflare, so your site gets a real domain and free
HTTPS without opening any ports on your server's firewall. This needs to run somewhere with
internet access — a VPS, home server, Raspberry Pi, etc.

### First-time setup

1. **Point your domain at Cloudflare**, if it isn't already (Cloudflare dashboard > your domain >
   Overview > follow the nameserver instructions).

2. **Create a tunnel:** Cloudflare dashboard > Zero Trust > Networks > Tunnels > Create a tunnel >
   Cloudflared. Name it (e.g. `personal-site`).

3. **Set the public hostname**, still in that tunnel's setup: enter your subdomain (e.g.
   `site.yourdomain.com`), service type **HTTP**, and service address **`site:8080`** — `site` is
   the name of the service in `docker-compose.yml`, and Docker resolves it automatically since
   both containers share the `internal` network. This step also creates the DNS record for you —
   no manual entry needed.

4. **Install Docker Compose on the server**, if `docker compose version` fails. On Debian/Ubuntu
   with Docker's official packages:
   ```
   sudo apt-get update && sudo apt-get install docker-compose-plugin
   ```

5. **Copy the compose file to the server** — only `docker-compose.yml` is needed, not the rest of
   this repo. For example, from your Mac:
   ```
   ssh you@your-server 'mkdir -p ~/personal-site'
   scp docker-compose.yml you@your-server:~/personal-site/
   ```

6. **Add the tunnel token.** Copy the token shown in the tunnel's setup page, and on the server
   create `~/personal-site/.env` containing:
   ```
   TUNNEL_TOKEN=paste-your-token-here
   ```
   Keep this file private — anyone with the token can route traffic through your tunnel. Don't
   commit it; it's excluded from git and from the Docker build.

7. **Remove any containers you started by hand** with `docker run` (check with `docker ps`), so you
   don't end up with two site containers and two tunnel connectors:
   ```
   docker stop site cloudflared && docker rm site cloudflared
   ```

8. **Start everything:**
   ```
   cd ~/personal-site
   docker compose up -d
   ```
   In the Cloudflare dashboard, the tunnel should switch to "Healthy" within a few seconds.

9. **Visit `https://site.yourdomain.com`.** It should load your site with a valid certificate,
   issued and renewed automatically by Cloudflare.

The `site` service publishes no port to the host (only `cloudflared` can reach it, over the
internal Docker network), so nothing here needs port 80 or 443 open.

### Updating the site

Commit your changes, then from this folder on your Mac run:
```
./deploy.sh
```
It builds and pushes the image, replaces the `site` container on the server, and checks that the
server is running the new version and every page loads. It stops with a message if anything fails.

**One-time setup:** copy `.deploy.env.example` to `.deploy.env` and fill in your server's details
(git ignores that file). To stop being asked for your SSH key's passphrase, save it in the macOS
Keychain with `/usr/bin/ssh-add --apple-use-keychain ~/.ssh/your_key`, and add `UseKeychain yes`
and `AddKeysToAgent yes` under `Host *` in `~/.ssh/config`.

**By hand**, the same steps are:

1. **On your Mac**, build and push:
   ```
   docker buildx build --builder multiplat --platform linux/amd64,linux/arm64 -t wavedalpaca/personal-site:latest --push .
   ```
2. **On the server**, in `~/personal-site`:
   ```
   sudo docker compose pull site && sudo docker compose up -d site
   ```
   Pulling only downloads the image; `up -d` is what replaces the running container. To update
   cloudflared too, leave off `site` in both commands. Run `sudo docker image prune` now and then
   to delete old images.

If the browser still shows the old version, hard-refresh (Cmd+Shift+R), or purge Cloudflare's
cache: your domain > Caching > Configuration > Purge Everything.

If you change `docker-compose.yml` itself, copy it to the server again (step 5) before running
the commands above.

### Alternative: your own reverse proxy

If you'd rather not use Cloudflare Tunnel, you can instead add an A record in Cloudflare's DNS tab
pointing at your server's public IP (orange-cloud on for edge HTTPS), and run a reverse proxy such
as Caddy in front of this site's container, which can fetch its own Let's Encrypt certificate
automatically. That approach needs ports 80/443 open on your server, and more of your own upkeep,
but gives you more control if you're already running other services on that machine.
