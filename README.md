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
   This container is particularly intended for use with [rootless Docker](https://thomasweise.github.io/posts/2026-11-17-installing-rootless-docker-on-ubuntu-in-china) installations and should [not be used in rootful Docker environments](#49-the-chromium-sandbox-helper-is-made-setuid-root).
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

### 4.1. The container is the outer security boundary
This image is intentionally run with a privileged setup phase: the container starts as `root`, starts the system D-Bus daemon, prepares runtime directories, and only then switches to the unprivileged account `user`.
WorkBuddy itself, including its GUI process and CLI subprocesses, runs as `user`.
The containment therefore depends on Docker (or rootless Docker) as the outer boundary.
Do not run these scripts on a trusted multi-user host where arbitrary local users should be kept away from the container's resources.


### 4.2. X11 display access is deliberately broad
The run scripts call `xhost +local:` before starting the container.
This authorizes local connections to the X server.
We use `xhost +local:` explicitly because it does not depend on user names or user IDs:
the X server sees the host-side credentials of the container processes, which vary between rootful Docker, rootless Docker, user-namespace remapping, and different host users.
Do not replace this with `xhost +SI:localuser:NAME` or a numeric UID unless you control the whole setup:
neither the visible user name nor UID is stable across those modes.
The consequence is that any local process on the host can connect to the X display while this rule is active.


### 4.3. A stricter X11 alternative: Xauthority cookies
If the broad `xhost +local:` rule is undesirable, the alternative is to keep host access control enabled and share the host session's `Xauthority` cookie with the container.
Authorization is then based on the `MIT-MAGIC-COOKIE-1` secret rather than on UIDs or user names, so it also works across rootful/rootless setups.
Copy the cookie file to a location readable by the container's `user`, mount it read-only, and set `XAUTHORITY` to that path inside the container.
Do not make the cookie file world-readable:
anyone who can read it can access your display.
Also note that the X11 Unix socket is mounted into the container, so any process inside the container can reach the X server if it obtains valid authorization.


### 4.4. WorkBuddy's CLI sandbox uses the bubblewrap backend
The image sets `WB_SANDBOX_BACKEND=bwrap`, and `start_session.sh` also forwards this variable with `bwrap` as fallback.
WorkBuddy's CLI sandbox needs to create isolated process environments.
In this container, the default minijail backend has failed during mount setup with exit code 251 (`MINIJAIL_ERR_MOUNT`) or degraded to seccomp-only without the namespace/mount layer.
The bubblewrap backend is used instead, with `/usr/bin/bwrap` installed setuid root; it keeps the CLI sandbox enabled and does not disable sandboxing.
If you change this variable back to `minijail`, shell commands and other tool subprocesses may fail or lose the namespace/mount layer.
Bubblewrap in this configuration does not depend on unprivileged user namespaces; it depends on the setuid helper and the `--cap-add SYS_ADMIN` container capability.


### 4.5. Ambient capabilities are required for the CLI sandbox
`start_session.sh` uses `setpriv` to change to `user` while placing `cap_sys_admin` and the related capabilities into the inheritable and ambient capability sets.
Ambient capabilities survive the later `execve` chain into `dbus-run-session`, `start_workbuddy.sh`, Electron, and the CLI sandbox.
This is what allows the sandbox to create its jailed subprocesses.
The diagnostics printed by `start_workbuddy.sh` show the effective and ambient capability sets so that a broken handoff is visible at startup.


### 4.6. Why the bubblewrap helper is setuid root
`start_session.sh` deliberately keeps `cap_sys_admin` and the related capabilities in the ambient set for the `user` account.
Bubblewrap 0.12 does not support a non-setuid helper launched from a process that already has ambient capabilities: it aborts with `Unexpected capabilities but not setuid, old file caps config?`.
The image therefore installs `/usr/bin/bwrap` as `root:root` with mode `4755`.
This is Bubblewrap's supported privileged mode; it does not disable the CLI sandbox.

Do not remove the setuid bit while the ambient-capability handoff is enabled.
Doing so makes shell commands fail with the error above.
Conversely, removing the ambient capabilities and relying on unprivileged user namespaces is not a drop-in replacement in this nested Docker setup: sandbox setup can reach `pivot_root: Operation not permitted`.

The setuid bit only works if the Docker host does not force `no-new-privs` and the container mount is not `nosuid`.
The provided run scripts intentionally do not add `--security-opt no-new-privs=true` and the container root filesystem is not mounted `nosuid`.
Because this is a privileged helper, keep Bubblewrap updated and treat the container as the isolation boundary.
The minijail backend is intentionally not used: in this environment it either fails mount setup with `MINIJAIL_ERR_MOUNT` or degrades to seccomp-only without the namespace/mount layer.


### 4.7. `--cap-add SYS_ADMIN` is required at container startup
The capability handoff described above only works if `cap_sys_admin` is present in the container's capability bounding set.
Docker's default capability set does not include it, so the run scripts pass `--cap-add SYS_ADMIN` to `docker run`.
Do not remove this flag when running the image manually.
Under rootless Docker, the meaning of this capability is scoped to the user namespace, but the flag should still be kept.
This setting grants powerful capabilities inside the container; it is not the same as `--privileged`, and the image does not use `--privileged` and does not mount the Docker socket.


### 4.8. Electron's own sandbox is weakened for GUI compatibility
To make dialogs such as "Save As" work, `start_session.sh` sets `GLYCIN_DISABLE_SANDBOX=i-know-the-risks`.
This weakens Electron/Chromium's internal sandbox inside the container.
It is separate from the CLI sandbox discussed above.
The trade-off is acceptable only because the container is intended to provide the outer isolation.
Do not reuse this setting for a WorkBuddy installation running directly on the host.


### 4.9. The Chromium sandbox helper is made setuid root
The installer changes the ownership and mode of `/opt/WorkBuddy/chrome-sandbox` to `root:root` and `4755`.
This setuid-root helper is required by some Chromium-based sandbox modes.
It is another reason to treat the container as the isolation boundary.
With rootless Docker, the container's "root" is normally mapped to an unprivileged host user, which reduces the impact; with rootful Docker, it is literally host root.
**Therefore, do not use this image under rootful docker.**


### 4.10. User-namespace support is assumed, not enforced
`install_workbuddy.sh` writes `kernel.unprivileged_userns_clone=1` to `/etc/sysctl.d/99-userns.conf`, but containers normally do not apply `/etc/sysctl.d` at runtime, and this kernel setting is host-wide.
Do not rely on that file being effective.
Bubblewrap and the CLI sandbox need usable namespaces at runtime.
If your host disables unprivileged user namespaces, enable them on the host or accept that the sandbox may not work.


### 4.11. Host networking is used for convenience
The provided run scripts use `--network host`.
This avoids NAT and port-forwarding problems for the GUI and local services, but it also places the container in the host's network namespace:
processes inside the container can reach host-local services such as `127.0.0.1:PORT`.
Use a bridge network with explicitly published ports if that level of access is unacceptable for your environment.


### 4.12. Shared directories and volume permissions are intentionally permissive
The run scripts create the shared directory if necessary and suggest `chmod 777` so that the container's `user` can write to it.
This is convenient but broad; any local user who can access that directory may read or modify the shared files.
Prefer ownership or ACLs that grant access only to the host user and the container UID (`1001` by default).
The persistent Docker volumes for `~/.workbuddy` and `~/WorkBuddy` contain session data, configuration, and possibly credentials, so treat them as sensitive and do not publish or copy them casually.


### 4.13. Crashpad directories are made world-writable inside the container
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
