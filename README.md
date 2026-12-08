[![https://thomasweise.github.io](https://shields.io/badge/home-thomasweise.github.io-009000)](https://thomasweise.github.io)

# A plain WorkBuddy Docker image.

## 1. Introduction
This is a plain [Docker](https://www.docker.com) image of the [WorkBuddy](https://www.workbuddy.cn) agent based on [Ubuntu](https://ubuntu.com) [Linux](https://thomasweise.github.io/tags/linux).
You can find the image at [`ghcr.io/thomasweise/workbuddy_plain`](https://github.com/thomasWeise/workbuddy_plain/pkgs/container/workbuddy_plain).
More is explained in this [blog post](https://thomasweise.github.io/posts/2026-11-30-workbuddy-docker-containers).
**This project is not affiliated with or supported by Tencent or WorkBuddy.
This is an unofficial Docker image.
It is not endorsed or supported by Tencent or WorkBuddy.**

WorkBuddy normally runs in a Chrome Sandbox.
However, here we put it *additionally* into a Docker container.
So it runs in a sandbox inside a container.

By putting WorkBuddy into a container, we can develop images where all the software and tools that WorkBuddy needs are installed together in a consistent image.
For example, in [`workbuddy_cs`](https://thomasweise.github.io/workbuddy_cs), we put a computer science pipeline on top of this plain installation.
Without the container, we would need to install many additional tools into our productive system.
With the container, the setup and maintenance should become easier.

One might think that putting WorkBuddy into the Docker container would also improve security.
However, this is not really the case:
We had to make too many [concessions and modifications](#4-security-and-capability-notes) to get it to work.
This image is **ony intended for use with [rootless Docker](https://thomasweise.github.io/posts/2026-11-17-installing-rootless-docker-on-ubuntu-in-china)** installations.
Usage with **rootful Docker environments is unsupported and strictly discouraged.**


## 2. Run the Image
You can either run this image via the provided script or manually.
Either way, after starting the container, you can log in as described in [Section&nbsp;3.1](#31-logging-in).
After that, you can use WorkBuddy as discussed in [Section&nbsp;3.2](#32-using-workbuddy).

**Connection Issues:**
If your internet connection is unstable, it may take a few attempts to download the image.
The image is not small.
This download issue only occurs during the first launch of the image&nbsp;(or if you update it later on).
If you experience connection issues, you can combine the [script-based execution](#21-run-it-via-provided-script) with our [`tryForever.sh`](https://thomasweise.github.io/posts/2026-03-09-repeating-until-success-linux) shell script.


### 2.1. Run it via provided script
Under Ubuntu Linux, you can run the container with the script [`workbuddy_plain_run.sh`](https://thomasweise.github.io/workbuddy_plain/workbuddy_plain_run.sh).
If the container image is not yet downloaded to your machine, this script will automatically download it.
This script will take three optional parameters:

- The directory to mount into WorkBuddy, by default `"/tmp/workbuddy"`.
  This folder will be created if it does not exist.
  You can point this to some folder with data in it that you want to share.
  The default setting just uses a temporary folder, where nothing important should be stored.
  But you may also choose to mount a folder of a permanent nature.
  This directory should have reading and writing permissions for the container.
  The easiest way to do this is to `chmod 777 <directory>`.
  The files created by WorkBuddy will initially be readable only by you.
  You can ask it to grant read/write permissions on all files to everyone.
- The version of the image to run, by default `"latest"`
- The mode of the image to use.
  By default, this uses the image [`ghcr.io/thomasweise/workbuddy_plain`](https://github.com/thomasWeise/workbuddy_plain/pkgs/container/workbuddy_plain) from the GitHub package repository.
  If you set this to `"local"`, then you can also run a Docker image that you built locally using, e.g., the scripts [`workbuddy_plain_build.sh`](https://thomasweise.github.io/workbuddy_plain/workbuddy_plain_build.sh) and our [`Dockerfile`](https://thomasweise.github.io/workbuddy_plain/Dockerfile).

This script will also create two named Docker volumes&nbsp;(`workbuddy_plain_config` and `workbuddy_plain_workspace`) where the persistent configuration and session data of WorkBuddy will be stored.
This should allow us in theory to migrate to new versions of the image without data loss.


### 2.2. Run it by Hand from the Shell
Alternatively, you can run the image by hand.
**Unlike using the [script](#21-run-it-via-provided-script), this may not offer persistent storage of workspace/configuration data.**
This will also download the image if it is not downloaded yet.

Notice that in order to run the image properly, you need to first set `xhost +local:` on your system.
This is needed so that WorkBuddy can access your screen.
You would do something like

```bash
xhost +local:

docker run -it --rm \
  --name workbuddy_plain \
  --network host \
  --cap-add SYS_ADMIN \
  --cap-add NET_ADMIN \
  --cap-add SYS_PTRACE \
  --shm-size=1g \
  -e DISPLAY=$DISPLAY \
  -v /tmp/.X11-unix:/tmp/.X11-unix \
  -v /path/to/folder/you/want/to/mount/into/image:/home/user/workbuddy-data \
  -v /etc/localtime:/etc/localtime:ro \
  -v /etc/timezone:/etc/timezone:ro \
  "ghcr.io/thomasweise/workbuddy_plain:latest"
```

**Notice:** This simple execution command does not take care of storing WorkBuddy's session/history/configuration data in additional volumes.
These data are stored in the writable layer of the container.
If you move to another version of our images, that data will be lost.
The scripts should be able to save the data.


## 3. Usage
After you have started the container as described above, a WorkBuddy window will pop up.

### 3.1. Logging In
When you start the container, you first need to log in.
For this, you should ideally have a [WeChat](https://www.wechat.com/en) account.

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_sign_in_1.png" style="width:80%;border:2px solid black;border-radius:8px" alt='The log in window appears. You click "Sign in" in the login screen.' />
<figcaption>The log in window appears. You click "Sign in" in the login screen.</figcaption>
</figure>

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_sign_in_2.png" style="width:80%;border:2px solid black;border-radius:8px" alt="After the click, it may take a second until the container-internal browser pops up." />
<figcaption>After the click, it may take a second until the container-internal browser pops up.</figcaption>
</figure>

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_sign_in_3.png" style="width:80%;border:2px solid black;border-radius:8px" alt="It shows you a WeChat confirmation QR-code&nbsp;(here redacted with the gray rectangle)." />
<figcaption>It shows you a <a href="https://www.wechat.com/en">WeChat</a> confirmation QR-code&nbsp;(here redacted with the gray rectangle).</figcaption>
</figure>

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_sign_in_4.png" style="width:80%;border:2px solid black;border-radius:8px" alt="Using WeChat on your phone, you scan this QR code&hellip;" />
<figcaption>Using <a href="https://www.wechat.com/en">WeChat</a> on your phone, you scan this QR code&hellip;</figcaption>
</figure>

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_sign_in_5.png" style="width:80%;border:2px solid black;border-radius:8px" alt="&hellip;and allow it to use your information." />
<figcaption>&hellip;and allow it to use your information.</figcaption>
</figure>

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_sign_in_6.png" style="width:80%;border:2px solid black;border-radius:8px" alt="The browser will change to a confirmation. After the browser content has changed, you can close it." />
<figcaption>The browser will change to a confirmation. After the browser content has changed, you can close it.</figcaption>
</figure>

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_sign_in_7.png" style="width:80%;border:2px solid black;border-radius:8px" alt="You are now logged into WorkBuddy." />
<figcaption>You are now logged into WorkBuddy.</figcaption>
</figure>


### 3.2. Using WorkBuddy
Now you can use WorkBuddy.

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_example_1.png" style="width:80%;border:2px solid black;border-radius:8px" alt="Here I instruct WorkBuddy to create a simple Python file, run it, store its output in the mounted folder, and set all permissions to the generated files so that I can edit them."/>
<figcaption>Here I instruct WorkBuddy to create a simple Python file, run it, store its output in the mounted folder, and set all permissions on the generated files so that I can edit them.</figcaption>
</figure>

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_example_2.png" style="width:80%;border:2px solid black;border-radius:8px" alt="WorkBuddy begins to work." />
<figcaption>WorkBuddy begins to work.</figcaption>
</figure>

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_example_3.png" style="width:80%;border:2px solid black;border-radius:8px" alt="It shows me the contents of the file it created." />
<figcaption>It shows me the contents of the file it created.</figcaption>
</figure>

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_example_4.png" style="width:80%;border:2px solid black;border-radius:8px" alt="And it explains what it did." />
<figcaption>And it explains what it did.</figcaption>
</figure>

<figure>
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_example_5.png" style="width:80%;border:2px solid black;border-radius:8px" alt="And the files appear indeed in the mounted folder." />
<figcaption>And the files appear indeed in the mounted folder.</figcaption>
</figure>


## 4. Security and Capability Notes
This image keeps WorkBuddy's Linux CLI sandbox enabled, but selects the Bubblewrap backend in an environment where Bubblewrap user namespaces are unavailable.
WorkBuddy therefore degrades to its seccomp-only supervisor.
Docker remains the real outer boundary.


### 4.1. The container is the outer security boundary
The image starts as `root`, installs software, prepares runtime directories, starts D-Bus, and then launches WorkBuddy as the unprivileged account `user`.  
No inheritable or ambient capabilities are handed to that session.

Therefore:

- Docker, preferably rootless Docker, is the main isolation boundary;
- the CLI sandbox adds approval rules, denied paths, banned-program checks, and pre-write backups, but it does not provide mount-namespace isolation here;
- do not treat the `user` account inside the container as a strong boundary against processes already inside the container;
- do not expose the Docker socket;
- do not run this image on a trusted multi-user host where arbitrary local users should be isolated from the container's resources;
- do not reuse these launch settings for a host installation of WorkBuddy.

The degraded sandbox is defense-in-depth.  
It restricts WorkBuddy subprocesses through a seccomp notify supervisor, but it does not replace Docker.


### 4.2. X11 display access is deliberately broad
The run scripts call `xhost +local:` before starting the container.  
This authorizes local connections to the X server.  
We use it because the credentials seen by the X server vary between rootful Docker, rootless Docker, user-namespace remapping, and different host users.  
A fixed user name or UID is not stable across those modes.

The consequence is important: any local process on the host can connect to the X display while this rule is active.  
Use this image only in an environment where that is acceptable.


### 4.3. A stricter X11 alternative: Xauthority cookies
If `xhost +local:` is undesirable, keep host access control enabled and share the host session's Xauthority cookie with the container.  
Authorization then depends on the `MIT-MAGIC-COOKIE-1` secret instead of on UIDs or user names.

Copy the cookie file to a location readable by the container's `user`, mount it read-only, and set `XAUTHORITY` to that path inside the container.  
Do not make the cookie file world-readable: anyone who can read it can access the display.  
Also note that the X11 Unix socket is mounted into the container, so any container process with valid authorization can reach the X server.


### 4.4. WorkBuddy's CLI sandbox selects Bubblewrap
The image sets `WB_SANDBOX_BACKEND=bwrap`, keeps `ENABLE_LINUX_SANDBOX_CLI=1` and `WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI=1`, and `start_session.sh` forwards those values.

Because Bubblewrap user namespaces are unavailable in this container, WorkBuddy cannot create a namespace sandbox.
Its own probe reports `user_ns=false` and it degrades to `level=seccomp_only` with `seccomp_mode=notify_supervisor`.
The CLI sandbox is active, but without a separate mount namespace.


### 4.5. Bubblewrap stays unprivileged
The image installs the distribution `bubblewrap` package explicitly.
`/usr/bin/bwrap` is mode `0755`, not setuid.
No compiler toolchain and no setuid build are needed.

The binary is present so WorkBuddy can probe and select the backend.
The namespace path itself is unavailable in this container, so WorkBuddy falls back to seccomp-only supervision.
This is deliberate: the earlier attempt to build a setuid-capable Bubblewrap added privileges and complexity without making the nested sandbox reliable.


### 4.6. No capabilities are handed to the session
`start_session.sh` uses `setpriv --reuid=user --regid=user --init-groups --inh-caps=-all --ambient-caps=-all`.
Both the effective and ambient capability sets are empty.

WorkBuddy's seccomp-only fallback does not require ambient capabilities.
This is the central improvement over the earlier privileged Bubblewrap design: the policy layer is retained without handing `CAP_SYS_ADMIN` and friends to the session.


### 4.7. No extra Docker capabilities are required
The run scripts do not add `--cap-add SYS_ADMIN`, `--cap-add NET_ADMIN`, or `--cap-add SYS_PTRACE`.
Adding them would grant unnecessary privileges without enabling the Bubblewrap namespace path, because the failure here is the missing user namespace, not the capability set.


### 4.8. No setuid Bubblewrap helper is used
`/usr/bin/bwrap` is mode `0755`, not setuid.
The WorkBuddy CLI sandbox does not depend on setuid Bubblewrap in this image. Neither does the Chromium GUI, as described in section 4.10.


### 4.9. Electron's sandbox is disabled for container use
`start_workbuddy.sh` launches WorkBuddy with `--no-sandbox`. Chromium's zygote requires PID and network namespaces, and those are not permitted in this Docker setup:

```text
Failed to move to new namespace: PID namespaces supported,
Network namespace supported, but failed: errno = Operation not permitted
```

Making the SUID helper setuid does not solve this; it changes which check fails. Docker is therefore the GUI sandbox boundary.  
To make dialogs such as "Save As" work, `start_session.sh` also sets:

```text
GLYCIN_DISABLE_SANDBOX=i-know-the-risks
```

This is separate from the WorkBuddy CLI sandbox discussed above. Do not reuse these settings for a WorkBuddy installation directly on the host.


### 4.10. The Chromium sandbox helper is not setuid root
Because the GUI is launched with `--no-sandbox`, `/opt/WorkBuddy/chrome-sandbox` is not used. `install_workbuddy.sh` keeps it at `root:root 0755`, and the build verifier asserts that mode. This avoids an unnecessary setuid helper. This is separate from the unprivileged `bwrap` backend probe in section 4.5. Rootless Docker is still preferred; rootful Docker remains discouraged.


### 4.11. Build-time and post-build verification
The Docker build verifies that:

- `bubblewrap` is installed, `/usr/bin/bwrap` is not setuid, and `bwrap --version` works;
- `/opt/WorkBuddy/chrome-sandbox` is owned by `root` and has mode `0755`;
- `/usr/local/bin/start_workbuddy.sh` passes `--no-sandbox` to WorkBuddy;
- the sandbox environment variables and `WB_SANDBOX_BACKEND=bwrap` are forwarded;
- the session has no effective or ambient capabilities;
- a 6 GiB virtual address space can still be reserved, so the old 4 GiB `RLIMIT_AS` regression has not returned;
- all tools exist, report versions, and work as `user`;
- `app.asar` contains no forced sandbox-disable assignment and the CLI config reports `sandbox.enabled=false`;
- WorkBuddy's managed Python and Node aliases resolve to the apt-installed system runtimes;
- the sandbox supervisor binaries and seccomp mode are recorded.

The inner verifier is executed through the real capability-free `start_session.sh` path. It records sandbox helper processes and sockets as information rather than requiring them, because the WorkBuddy GUI is not running during that check. It also cannot run a command through the seccomp supervisor end to end: that path requires an authenticated WorkBuddy session and WorkBuddy's internal IPC protocol. The `chrome-sandbox` mode check and the static `--no-sandbox` launch-flag check are the guards against GUI startup aborts.

The GitHub Actions workflow repeats the same verification in a freshly started container.
The output of the verification is in the Action's logs.
ACP and background command execution remain informational skips.


### 4.12. Host networking is used for convenience
The provided run scripts use `--network host`.  
This avoids NAT and published-port problems for the GUI and local services, but it also places the container in the host network namespace: processes inside the container can reach host-local services such as `127.0.0.1:PORT`.

Use a bridge network with explicitly published ports if that level of access is unacceptable.


### 4.14. Shared directories and volume permissions are intentionally permissive
The run scripts create the shared directory if necessary and suggest `chmod 777` so that the container's `user` can write to it.  
This is convenient but broad; any local user who can access that directory may read or modify the shared files.

Prefer ownership or ACLs that grant access only to the host user and the container UID (`1001` by default).  
The persistent Docker volumes for `~/.workbuddy` and `~/WorkBuddy` contain session data, configuration, and possibly credentials, so treat them as sensitive.


### 4.15. WorkBuddy profile directories are prepared before dropping privileges
`start_session.sh` creates `/home/user/.workbuddy`, `/home/user/.workbuddy/app`, and the Crashpad directories while still running as root, and chowns each one to `user`.  
This matters because WorkBuddy creates `SingletonLock` directly in `.workbuddy/app`.
If that parent directory were left root-owned, GUI startup would abort with `Failed to create .../SingletonLock: Permission denied`.  
The Crashpad directories additionally receive `chmod -R 777` so that the GUI process can write crash reports regardless of setup details.
This is permissible inside the container, but it is another reason not to expose the container's internal state to untrusted local users.
If the configuration volume is shared with the host, these directories are part of persistent state and should be considered sensitive.


### 4.16. WorkBuddy uses the system Python and Node runtimes
The WorkBuddy deb bundles its own Python and Node runtimes under `/opt/WorkBuddy/resources/runtime`, adding roughly 596 MB to the image. 
`use_system_runtimes.sh` replaces those two runtime roots with symlinks to small synthetic roots whose `bin`, `lib`, `include`, and `share` directories point at the apt-installed system runtimes.
It is idempotent and runs both at build time and from `start_session.sh` on every container start.
This matters because a persisted config volume otherwise keeps stale version labels and WorkBuddy injects outdated PATH entries.
Besides reducing the image size, this has the advantage that WorkBuddy's view on Python and JavaScript are identical to what the host system has.
Things that WorkBuddy installs, if it would do so, become available to the whole system and everything that we install becomes available to WorkBuddy.

The image installs `python3-pip`, `python3-venv`, and `python-is-python3`, so `/home/user/venv` has `python`, `python3`, `pip`, and `ensurepip`. 
Optional packages `numpy` and `requests` are installed into that venv at build time. 
`ENV PATH="/home/user/venv/bin:/home/user/nodeenv/bin:${PATH}"` and `ENV VIRTUAL_ENV="/home/user/venv"` activate it for every container process. 
WorkBuddy's managed default venv path, `~/.workbuddy/binaries/python/envs/default`, is a symlink to `/home/user/venv`. 
This lets downstream images such as `workbuddy_cs` install their Python packages into the same environment.
It also makes all installed packages directly available to WorkBuddy as-is.

Node has no virtual-environment mechanism. Its equivalent here is a user-owned npm global prefix: `/home/user/nodeenv`, exposed through `NPM_CONFIG_PREFIX`, `NODE_PATH`, and the PATH entry above. 
`npm install -g` therefore writes as `user`, not root, and those packages are visible to Node programs.

The missing `cli-connector-packages/bin` and `external-packages/pdf-cli` PATH directories are created as well. 
Two broker shim files missing from WorkBuddy's active shim directory are copied from its bundled agent-harness copy. 
The managed version aliases are not pinned to a fixed version: they follow whatever apt installed. 
WorkBuddy still advertises its internally compiled version labels in PATH; both labels resolve to the system runtimes, so this is only a naming mismatch.
`NO_PROXY` is set for loopback so `curl` does not send localhost requests to WorkBuddy's HTTP proxy.
The verifier records and checks both versions, the default venv, the npm prefix, the PATH directories, the broker shim files, and `pip freeze` / `npm list -g` on every build.


## 5. License
Copyright (C) 2026 [Thomas Weise](https://thomasweise.github.io) (汤卫思教授)

Dr. [Thomas Weise](https://thomasweise.github.io) (see [Contact](#6-contact)) holds the copyright of these scripts.
The scripts are provided to the public as open source software under the [GNU GENERAL PUBLIC LICENSE, Version 3, 29 June 2007](https://thomasweise.github.io/moptipy/LICENSE.html).

**This license only applies to the scripts in this package.
It obviously does NOT apply to the WorkBuddy software, Docker itself, or anything else contained in the Docker images.
These are obviously under the copyright of their copyright holders.**

All scripts here are free software: you can redistribute them and/or modify them under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.
All scripts and programs here are distributed in the hope that they will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
You should have received a copy of the GNU General Public License along with them.
If not, see <https://www.gnu.org/licenses/>.

**If you feel that this repository or image infringes any of your property rights, please contact me.**

**This project is not affiliated with or supported by Tencent or WorkBuddy. Unofficial Docker image; not endorsed or supported by Tencent or WorkBuddy.**


## 6. Contact
If you have any questions or suggestions, please contact
Prof. Dr. [Thomas Weise](https://thomasweise.github.io) (汤卫思教授) of the
School of Artificial Intelligence and Big Data ([人工智能与大数据学院](http://www.hfuu.edu.cn/aibd)) at
[Hefei University](http://www.hfuu.edu.cn/english) ([合肥大学](http://www.hfuu.edu.cn)) in
Hefei, Anhui, China (中国安徽省合肥市) via
email to [tweise@hfuu.edu.cn](mailto:tweise@hfuu.edu.cn) with CC to [tweise@ustc.edu.cn](mailto:tweise@ustc.edu.cn).
