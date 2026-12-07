[![https://thomasweise.github.io](https://shields.io/badge/home-thomasweise.github.io-009000)](https://thomasweise.github.io)

# A plain WorkBuddy Docker image.

## 1. Introduction
This is a plain [Docker](https://www.docker.com) image of the [WorkBuddy](https://www.workbuddy.cn) agent based on [Ubuntu](https://ubuntu.com) [Linux](https://thomasweise.github.io/tags/linux).
You can find the image at [`ghcr.io/thomasweise/workbuddy_plain`](https://github.com/thomasWeise/workbuddy_plain/pkgs/container/workbuddy_plain).
More is explained in this [blog post](https://thomasweise.github.io/posts/2026-11-30-workbuddy-docker-containers).
**This project is not affiliated with or supported by Tencent or WorkBuddy. Unofficial Docker image; not endorsed or supported by Tencent or WorkBuddy.**

WorkBuddy normally runs in a Chrome Sandbox.
However, here we put it *additionally* into a Docker container.
So it runs in a sandbox inside a container.

This has two advantages:

1. We can mount a directory into the container to share data.
   We also need to allow WorkBuddy to access the screen&nbsp;(and we had to [weaken its inner sandbox](#4-security-and-capability-notes) to make it work).
   Apart from that, we can more or less keep the system isolated from it.
   This container is particularly intended for use with [rootless Docker](https://thomasweise.github.io/posts/2026-11-17-installing-rootless-docker-on-ubuntu-in-china) installations and should **not be used in rootful Docker environments**.
   This should at least keep your data isolated from the agent unless you want to explicitly share it, offering an additional layer of protection against errors.
2. By putting WorkBuddy into a container, we can develop images where all the software and tools that WorkBuddy needs are installed together in a consistent image.
   For example, in [`workbuddy_cs`](https://thomasweise.github.io/workbuddy_cs), we put a computer science pipeline on top of this plain installation.
   Without the container, we would need to install many additional tools into our productive system.
   With the container, the setup and maintenance should become easier.

**Notice:** I am totally new to using AI tools.
Therefore, this is really a very very experimental setup.
I cannot guarantee that it will work.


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
This image deliberately gives WorkBuddy a working Linux CLI sandbox inside a Docker container.  
That requires several privileged mechanisms.  
They are safe only if Docker is treated as the real outer boundary and if the image is used in the intended single-user workflow.


### 4.1. The container is the outer security boundary
The image starts as `root`, installs software, prepares runtime directories, starts D-Bus, and then launches WorkBuddy as the unprivileged account `user`.  
However, the CLI sandbox, the Chromium helper, and several runtime checks still require privileges inside the container.

Therefore:

- Docker, preferably rootless Docker, is the main isolation boundary;
- do not treat the `user` account inside the container as a strong boundary against processes already inside the container;
- do not expose the Docker socket;
- do not run this image on a trusted multi-user host where arbitrary local users should be isolated from the container's resources;
- do not reuse these launch settings for a host installation of WorkBuddy.

The extra sandbox layers below are defense-in-depth.  
They restrict WorkBuddy subprocesses, but they do not replace Docker.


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


### 4.4. WorkBuddy's CLI sandbox uses Bubblewrap
The image sets:

```text
WB_SANDBOX_BACKEND=bwrap
```

and `start_session.sh` forwards this value with `bwrap` as fallback.

The default minijail backend was tested in this nested-container setup.  
It either failed during mount setup with exit code 251 (`MINIJAIL_ERR_MOUNT`) or degraded to seccomp-only without the namespace/mount layer.  
Minijail therefore does not provide the required sandbox here.

Bubblewrap is used instead.  
The CLI sandbox stays enabled; it is not disabled or replaced by a no-op.


### 4.5. Why Bubblewrap is built from source at v0.11.2
The distribution version of Bubblewrap in the base system is built without setuid support.  
When installed setuid, it rejects execution with:

```text
bwrap: setuid use of bubblewrap is not supported
```

The image therefore builds Bubblewrap from upstream tag `v0.11.2` with:

```text
-Dsupport_setuid=true
```

and installs it as:

```text
root:root 4755 /usr/bin/bwrap
```

This is a deliberate, explicit version pin.  
Upstream removed the `support_setuid` option in `v0.12.0`; current Bubblewrap releases no longer offer a setuid build.  
`v0.11.2` is the last release with the option and includes the fix for CVE-2026-41163.

Setuid mode is deprecated and security-sensitive.  
If it ever fails, the alternatives are not equivalent:

- non-setuid Bubblewrap requires unprivileged user namespaces, UID/GID mapping, mounts, and `pivot_root`; this failed in the tested nested environment;
- disabling the CLI sandbox removes this defense-in-depth layer entirely.

Because Docker is the outer boundary, this image chooses a working CLI sandbox over no sandbox.


### 4.6. Ambient capabilities are required for the session
`start_session.sh` uses `setpriv` to switch to `user` while placing the Bubblewrap-required capabilities into the inheritable and ambient capability sets.  
Ambient capabilities survive the later `execve` chain into `dbus-run-session`, `start_workbuddy.sh`, Electron, and the CLI sandbox.

The setuid-capable Bubblewrap build expects this configuration.  
Removing the ambient capability handoff while keeping this Bubblewrap mode will change the sandboxing behavior.

Diagnostics printed by `start_workbuddy.sh` show the effective and ambient capability sets so that a broken handoff is visible at startup.


### 4.7. Bubblewrap requires `SYS_ADMIN`, `NET_ADMIN`, and `SYS_PTRACE`
The capability handoff only works if all capabilities required by Bubblewrap are present in the container's capability bounding set.  
Docker's default capability set does not include `CAP_SYS_ADMIN`, `CAP_NET_ADMIN`, or `CAP_SYS_PTRACE`.  
Bubblewrap 0.11.2's privileged setup path requires all three, so the run scripts must pass:

```text
--cap-add SYS_ADMIN
--cap-add NET_ADMIN
--cap-add SYS_PTRACE
```

to `docker run`.  
Do not remove these flags when running the image manually.  
`SYS_ADMIN` alone causes `bwrap: capset failed: Operation not permitted`.

These flags are not the same as `--privileged`.
the image does not use `--privileged` and does not mount the Docker socket.  
Nevertheless, they grant powerful capabilities inside the container.  
Under rootless Docker, those capabilities are scoped to the user namespace, which is why rootless Docker is preferred.


### 4.8. The setuid helper needs permissive container mounts
The setuid Bubblewrap helper only works if the container is not launched with `no-new-privs` and the container root filesystem is not mounted `nosuid`.  
The provided run scripts therefore do not add:

```text
--security-opt no-new-privs=true
```

If you add that option, expect CLI sandbox failures.


### 4.9. Electron's own sandbox is weakened for GUI compatibility
To make dialogs such as "Save As" work, `start_session.sh` sets:

```text
GLYCIN_DISABLE_SANDBOX=i-know-the-risks
```

This weakens Electron/Chromium's internal sandbox inside the container.  
It is separate from the CLI sandbox discussed above.  
The trade-off is acceptable only because Docker is intended to provide the outer isolation.  
Do not reuse this setting for a WorkBuddy installation directly on the host.


### 4.10. The Chromium sandbox helper is made setuid root
The installer changes `/opt/WorkBuddy/chrome-sandbox` to:

```text
root:root 4755
```

This setuid-root helper is required by some Chromium-based sandbox modes.  
With rootless Docker, container root is normally mapped to an unprivileged host user, which reduces impact.  
With rootful Docker, container root is literally host root.  
Therefore, do not use this image under rootful Docker.


### 4.11. Build-time and post-build verification are different
The Docker build verifies that:

- Bubblewrap `v0.11.2` is built and installed;
- `/usr/bin/bwrap` is mode `4755`;
- all tools exist and report versions;
- user-space tools work under `user`;
- the session works in a capability-free `dbus-run-session` path with dummy environment variables.

A normal `docker build` does not have the capabilities required by the privileged Bubblewrap setup.  
Therefore, the full Bubblewrap runtime test and the real `start_session.sh` path are marked `STEP SKIP` during the build.

The GitHub Actions workflow follows the build with:

```text
docker run --rm \
  --cap-add SYS_ADMIN \
  --cap-add NET_ADMIN \
  --cap-add SYS_PTRACE \
  ...
```

and runs the same inner verifier through the real `start_session.sh`.  
That post-build step is the authoritative test that the privileged CLI sandbox starts successfully.


### 4.12. Build and verification tools remain in the image
Building the setuid-capable Bubblewrap requires `build-essential`, `meson`, `ninja-build`, `pkg-config`, `libcap-dev`, and `git`.  
These packages remain in the final image so that the build can be reproduced and the toolchain can be verified.

This increases the image surface.  
A future optimization could build Bubblewrap in a separate builder stage and copy only `/usr/bin/bwrap` into the final image, but the current image intentionally keeps the full toolchain so that version reporting and functional checks can cover it.


### 4.13. Host networking is used for convenience
The provided run scripts use `--network host`.  
This avoids NAT and published-port problems for the GUI and local services, but it also places the container in the host network namespace: processes inside the container can reach host-local services such as `127.0.0.1:PORT`.

Use a bridge network with explicitly published ports if that level of access is unacceptable.


### 4.14. Shared directories and volume permissions are intentionally permissive
The run scripts create the shared directory if necessary and suggest `chmod 777` so that the container's `user` can write to it.  
This is convenient but broad; any local user who can access that directory may read or modify the shared files.

Prefer ownership or ACLs that grant access only to the host user and the container UID (`1001` by default).  
The persistent Docker volumes for `~/.workbuddy` and `~/WorkBuddy` contain session data, configuration, and possibly credentials, so treat them as sensitive.


### 4.15. Crashpad directories are made world-writable inside the container
`start_session.sh` creates the WorkBuddy Crashpad directories and applies `chmod -R 777` to them so that the GUI process can write crash reports regardless of setup details.  
This is permissible inside the container, but it is another reason not to expose the container's internal state to untrusted local users.  
If the configuration volume is shared with the host, these directories are part of persistent state and should be considered sensitive.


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
