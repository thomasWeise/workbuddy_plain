[![https://thomasweise.github.io](https://shields.io/badge/home-thomasweise.github.io-009000)](https://thomasweise.github.io)

# A plain WorkBuddy Docker image.

## Table of Contents
- [1. Introduction](#1-introduction)
- [2. Tools Provided by this Image](#2-tools-provided-by-this-image)
  - [2.1. Programming Languages](#21-programming-languages)
  - [2.2. Web](#22-web)
  - [2.3. Command Line Tools](#23-command-line-tools)
- [3. Run the Image](#3-run-the-image)
  - [3.1. Run it via provided script](#31-run-it-via-provided-script)
  - [3.2. Run it by Hand from the Shell](#32-run-it-by-hand-from-the-shell)
- [4. Usage](#4-usage)
  - [4.1. Logging In](#41-logging-in)
  - [4.2. Using WorkBuddy](#42-using-workbuddy)
- [5. Security and Capability Notes](#5-security-and-capability-notes)
  - [5.1. Host network namespace sharing (high)](#51-host-network-namespace-sharing-high)
  - [5.2. X11 display access is deliberately broad (high)](#52-x11-display-access-is-deliberately-broad-high)
  - [5.3. Electron's sandbox is disabled for container use (high)](#53-electrons-sandbox-is-disabled-for-container-use-high)
  - [5.4. WorkBuddy's CLI sandbox degrades to seccomp-only supervision (high)](#54-workbuddys-cli-sandbox-degrades-to-seccomp-only-supervision-high)
  - [5.5. No Linux capabilities are handed to the session (medium)](#55-no-linux-capabilities-are-handed-to-the-session-medium)
  - [5.6. No address-space or memory cap is imposed (medium)](#56-no-address-space-or-memory-cap-is-imposed-medium)
  - [5.7. Root startup and profile preparation are followed by privilege dropping (medium)](#57-root-startup-and-profile-preparation-are-followed-by-privilege-dropping-medium)
  - [5.8. Shared directories and persistent volumes are permissive (medium)](#58-shared-directories-and-persistent-volumes-are-permissive-medium)
  - [5.9. WorkBuddy uses system runtimes and user-owned language environments (medium)](#59-workbuddy-uses-system-runtimes-and-user-owned-language-environments-medium)
  - [5.10. Loopback traffic bypasses WorkBuddy's HTTP proxy (low)](#510-loopback-traffic-bypasses-workbuddys-http-proxy-low)
  - [5.11. Runtime shims and broker files are part of the policy layer (low)](#511-runtime-shims-and-broker-files-are-part-of-the-policy-layer-low)
  - [5.12. Image environment variables are centralized (low)](#512-image-environment-variables-are-centralized-low)
  - [5.13. Build-time and post-build verification guard regressions (low)](#513-build-time-and-post-build-verification-guard-regressions-low)
  - [5.14. Timezone data and shared memory are deliberately minimal (informational)](#514-timezone-data-and-shared-memory-are-deliberately-minimal-informational)
  - [5.15. Failed approaches and the reasons we abandoned them](#515-failed-approaches-and-the-reasons-we-abandoned-them)
  - [5.16. Known tool and probe limitations](#516-known-tool-and-probe-limitations)
- [6. License](#6-license)
- [7. Contact](#7-contact)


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

Additionally, the container does add a security boundary, especially for files and privileges.
It is not a hardened sandbox, because we had to make several [concessions and modifications](#5-security-and-capability-notes) to make the GUI and tools work.
A native installation may retain stronger WorkBuddy-internal sandboxes, but it has no container filesystem boundary.
This image trades that for a real but imperfect outer boundary.
Treat it as defense in depth rather than as a replacement for careful host and account security.
This image is **only intended for use with [rootless Docker](https://thomasweise.github.io/posts/2026-11-17-installing-rootless-docker-on-ubuntu-in-china)** installations.
Usage with **rootful Docker environments is unsupported and strictly discouraged.**


## 2. Tools Provided by this Image
Our image offers a selection of pre-installed tools.


### 2.1. Programming Languages
[Python&nbsp;3](https://thomasweise.github.io/programmingWithPython) is installed in version&nbsp;3.14, with a local virtual environment in `/home/user/venv`.
As one of the most-used programming languages, Python offers a wide range of tools for creating programs.
You can use [virtualenv](https://virtualenv.pypa.io) to create additional isolated environments,
[pip](https://pypi.org/project/pip) install packages, and
[setuptools](https://setuptools.pypa.io) and [wheel](https://wheel.readthedocs.io) to build installable packages,

[Node.js](https://nodejs.org) (`node`, version&nbsp;24.19) and [npm](https://www.npmjs.com) (`npm`) are available as well.
Use [JavaScript](https://developer.mozilla.org/en-US/docs/Web/JavaScript) with Node.js to run programs outside a browser, build command-line tools and services, execute project scripts, and install JavaScript packages from npm.
This provides a working environment for general JavaScript and Node.js software development,
including package management through project-local `node_modules` directories.
Use the container's [Firefox](https://www.mozilla.org/firefox) browser if JavaScript must be tested in a browser context.


### 2.2. Web
The container's default browser is [Firefox](https://www.mozilla.org/firefox).
Use [Git](https://git-scm.com) to clone repositories, manage source history, and inspect changes; the `mcp-server-git` server below exposes common Git operations to WorkBuddy.
Use [curl](https://curl.se) for flexible HTTP/HTTPS requests and API calls, and [wget](https://www.gnu.org/software/wget) for straightforward recursive downloads and source archives.
[OpenSSH](https://www.openssh.org) is installed to support secure connections.


### 2.3. Command Line Tools
For compressing and uncompressing files, we have `tar`, `xz`, and `gzip`.
For comparing text files, we have `diffutils` and with `patch`, differences can be applied to files.
SVG graphics support is provided by `librsvg`.


## 3. Run the Image
You can either run this image via the provided script or manually.
Either way, after starting the container, you can log in as described in [Section&nbsp;4.1](#41-logging-in).
After that, you can use WorkBuddy as discussed in [Section&nbsp;4.2](#42-using-workbuddy).

**Connection Issues:**
If your internet connection is unstable, it may take a few attempts to download the image.
The image is not small.
This download issue only occurs during the first launch of the image&nbsp;(or if you update it later on).
If you experience connection issues, you can combine the [script-based execution](#31-run-it-via-provided-script) with our [`tryForever.sh`](https://thomasweise.github.io/posts/2026-03-09-repeating-until-success-linux) shell script.


### 3.1. Run it via provided script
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


### 3.2. Run it by Hand from the Shell
Alternatively, you can run the image by hand.
**Unlike using the [script](#31-run-it-via-provided-script), this may not offer persistent storage of workspace/configuration data.**
This will also download the image if it is not downloaded yet.

Notice that in order to run the image properly, you need to first set `xhost +local:` on your system.
This is needed so that WorkBuddy can access your screen.
You would do something like

```bash
xhost +local:

docker run -it --rm \
  --name workbuddy_plain \
  --network host \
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


## 4. Usage
After you have started the container as described above, a WorkBuddy window will pop up.

### 4.1. Logging In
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


### 4.2. Using WorkBuddy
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


## 5. Security and Capability Notes
This section is ordered by expected impact.
Each subsection states what we do, the security implication, and the reason for the choice.

Overall, the image is moderately safer than a native WorkBuddy installation.
It is much safer for filesystem access and accidental damage.
It is not a strong boundary against network or GUI-level attacks.

The strongest remaining issues are [host networking](#51-host-network-namespace-sharing-high), [X11 access](#52-x11-display-access-is-deliberately-broad-high), the disabled [Electron sandbox](#53-electrons-sandbox-is-disabled-for-container-use-high), and the degraded [CLI sandbox](#54-workbudbys-cli-sandbox-degrades-to-seccomp-only-supervision-high).
The remaining settings and trade-offs are [no session capabilities](#55-no-linux-capabilities-are-handed-to-the-session-medium), [no memory cap](#56-no-address-space-or-memory-cap-is-imposed-medium), [root startup](#57-root-startup-and-profile-preparation-are-followed-by-privilege-dropping-medium), [shared directories](#58-shared-directories-and-persistent-volumes-are-permissive-medium), [shared language environments](#59-workbuddy-uses-system-runtimes-and-user-owned-language-environments-medium), [loopback proxy bypass](#510-loopback-traffic-bypasses-workbuddys-http-proxy-low), [runtime shims](#511-runtime-shims-and-broker-files-are-part-of-the-policy-layer-low), [centralized environment](#512-image-environment-variables-are-centralized-low), [verification](#513-build-time-and-post-build-verification-guard-regressions-low), [timezone and shared memory](#514-timezone-data-and-shared-memory-are-deliberately-minimal-informational), [failed approaches](#515-failed-approaches-and-the-reasons-we-abandoned-them), and [known limitations](#516-known-tool-and-probe-limitations).


### 5.1. Host network namespace sharing (high)
*a) What we do.*
The host run scripts pass `--network host` to `docker run`.
The container therefore shares the host network namespace.
We keep this as the default and treat bridge networking as an experiment.

*b) Security implication.*
Processes inside the container can reach host-local services such as `127.0.0.1:PORT`.
A compromise inside the container is closer to the host network than it would be behind Docker NAT.
The bridge-network test failed with a missing X server, so removing this flag currently breaks the GUI.

*c) Why we do it and what the advantages are.*
Host networking avoids NAT and published-port problems for the GUI and local services.
It is the only configuration that we have confirmed to start the window reliably.
Use this image only on a trusted single-user host.


### 5.2. X11 display access is deliberately broad (high)
*a) What we do.*
The host run scripts call `xhost +local:` before starting the container.
They pass `DISPLAY` to the container and mount `/tmp/.X11-unix` into it.
The host scripts fail immediately if `DISPLAY` is unset or empty.

*b) Security implication.*
Any local process on the host can connect to the X display while the `xhost +local:` rule is active.
Any container process with display access can reach the mounted X11 socket.
An X11 client can inspect screen contents and synthesize input for other X11 clients.

*c) Why we do it and what the advantages are.*
X11 credentials vary between rootful Docker, rootless Docker, user-namespace remapping, and different host users.
A fixed user name or UID is not stable across those modes.
A stricter alternative is to keep host access control enabled and share an Xauthority cookie read-only.
The cookie must not be world-readable because any reader can access the display.


### 5.3. Electron's sandbox is disabled for container use (high)
*a) What we do.*
`start_workbuddy.sh` launches WorkBuddy with `--no-sandbox`.
`start_session.sh` also sets `GLYCIN_DISABLE_SANDBOX=i-know-the-risks`.
`/opt/WorkBuddy/chrome-sandbox` is kept as `root:root 0755` and is not setuid.

*b) Security implication.*
Chromium renderer and zygote isolation are disabled for the GUI.
A GUI compromise runs as the unprivileged `user` inside the container.
That user still has host networking and X11 access.
The non-setuid helper avoids an unnecessary local privilege-elevation target.

*c) Why we do it and what the advantages are.*
Chromium's zygote requires PID and network namespaces that this container cannot create.
The observed error is that namespace creation fails with `Operation not permitted`.
Making the SUID helper setuid changes which check fails and does not restore the GUI sandbox.
Docker remains the GUI boundary.
These settings must not be copied into a host installation of WorkBuddy.


### 5.4. WorkBuddy's CLI sandbox degrades to seccomp-only supervision (high)
*a) What we do.*
The image sets `ENABLE_LINUX_SANDBOX_CLI=1`, `WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI=1`, and `WB_SANDBOX_BACKEND=bwrap`.
`start_session.sh` forwards those values with image defaults.
WorkBuddy probes bwrap, finds that user namespaces are unavailable, and falls back to a seccomp user-notify supervisor.
Both old and new managed version labels resolve to the system runtimes.

*b) Security implication.*
There is no mount namespace and no bwrap filesystem boundary.
The effective layer is WorkBuddy's policy engine plus shell, Python, and Node runtime shims.
Approval rules, denied paths, banned-program checks, and pre-write backups still apply.
WorkBuddy's own `~/.ssh/` preset can ask for approval and may cause an unsandboxed rerun after approval.
We do not override that vendor policy.

*c) Why we do it and what the advantages are.*
Earlier attempts to make bwrap work required escalating capabilities and setuid helpers.
They still failed in this nested environment.
Disabling the CLI sandbox entirely removed the policy layer.
This design keeps the useful policy layer without privileged helpers.


### 5.5. No Linux capabilities are handed to the session (medium)
*a) What we do.*
`start_session.sh` uses `setpriv --reuid=user --regid=user --init-groups --inh-caps=-all --ambient-caps=-all`.
The run scripts do not add `SYS_ADMIN`, `NET_ADMIN`, or `SYS_PTRACE`.
The Docker socket is not mounted.
Rootless Docker is preferred.

*b) Security implication.*
Effective and ambient capability sets are empty.
The session cannot use `CAP_SYS_ADMIN` or related privileges.
A process inside the session remains an unprivileged user.
Docker remains the real isolation boundary.

*c) Why we do it and what the advantages are.*
The earlier setuid bwrap design required broad ambient capabilities and was unreliable.
The seccomp-only fallback does not require those capabilities.
This is the central improvement over that earlier design.


### 5.6. No address-space or memory cap is imposed (medium)
*a) What we do.*
We do not set `RLIMIT_AS` and do not impose a cgroup memory limit.
The image allows large virtual address reservations and large resident allocations.
The verifier checks that this capability remains available.

*b) Security implication.*
A single process can consume large amounts of memory and can affect host stability through the OOM killer.
This is an accepted resource-isolation trade-off.

*c) Why we do it and what the advantages are.*
The historical 4 GiB `RLIMIT_AS` was the worst failure in this project.
It crashed MCP servers and broke tools that reserve large address ranges.
Removing it fixed those failures.
Six GiB allocations and MCP tool calls now pass.


### 5.7. Root startup and profile preparation are followed by privilege dropping (medium)
*a) What we do.*
The container starts as root.
`start_session.sh` starts D-Bus and creates WorkBuddy profile directories while still root.
It chowns each directory to `user`.
It applies `chmod -R 777` to the Crashpad directory.
It then drops to `user`.

*b) Security implication.*
Root performs a small and bounded setup phase.
The Crashpad tree is world-writable inside the container.
If the configuration volume is shared with the host, those files are part of persistent state.

*c) Why we do it and what the advantages are.*
WorkBuddy creates `SingletonLock` directly under `.workbuddy/app`.
A root-owned parent directory causes GUI startup to abort.
Preparing the directories before dropping privileges avoids that failure.


### 5.8. Shared directories and persistent volumes are permissive (medium)
*a) What we do.*
The run scripts mount a shared host directory into `/home/user/workbuddy-data`.
They also mount named volumes for `.workbuddy` and `WorkBuddy`.
They create the shared directory with mode `0777` if it does not exist.
They suggest `chmod 777` when it already exists.

*b) Security implication.*
Any local user who can access the shared directory may read or modify its files.
The persistent volumes contain session data, configuration, and possibly credentials.
They should be treated as sensitive.

*c) Why we do it and what the advantages are.*
This makes it simple for the container user to write to shared files.
It avoids UID mismatches across rootful and rootless Docker.
Prefer ownership or ACLs that grant access only to the intended host user and container UID.


### 5.9. WorkBuddy uses system runtimes and user-owned language environments (medium)
*a) What we do.*
WorkBuddy's bundled Python and Node runtime trees are replaced by symlinks to synthetic roots.
Those roots point to the apt-installed Python and Node.
`/home/user/venv` is the real Python environment and WorkBuddy's managed venv path points to it.
`/home/user/nodeenv` is the npm global prefix and is exposed through `NPM_CONFIG_PREFIX` and `NODE_PATH`.
`pip install numpy requests` runs once at image build time.
Versions are detected dynamically and are not pinned in scripts.

*b) Security implication.*
The language environments are writable by `user` at runtime.
Packages installed into them become visible to WorkBuddy.
Build-time package installation trusts apt, PyPI, and npm.
WorkBuddy's internal version labels no longer match the resolved runtime versions.

*c) Why we do it and what the advantages are.*
The removed bundled runtimes consumed roughly 596 MB uncompressed.
WorkBuddy and the system now see the same Python and Node behavior.
Downstream images such as `workbuddy_cs` can install packages into the shared environments.
Dynamic detection avoids pinning tool versions.


### 5.10. Loopback traffic bypasses WorkBuddy's HTTP proxy (low)
*a) What we do.*
The image sets `NO_PROXY` and `no_proxy` for `localhost`, `127.0.0.1`, and `::1`.
`start_session.sh` forwards those values with defaults.

*b) Security implication.*
Local requests are not routed through WorkBuddy's HTTP proxy.
This reduces accidental disclosure of local API traffic to the proxy process.

*c) Why we do it and what the advantages are.*
The self-test found that `curl` sent localhost requests through the proxy and returned a proxy-generated body with exit code zero.
The loopback bypass avoids silent false success.


### 5.11. Runtime shims and broker files are part of the policy layer (low)
*a) What we do.*
WorkBuddy sets `BASH_ENV`, `PYTHONPATH`, and `NODE_OPTIONS` for runtime shims.
`use_system_runtimes.sh` copies two missing broker files into the active shim directory.
It also creates the empty `cli-connector-packages/bin` and `external-packages/pdf-cli` directories.

*b) Security implication.*
Shim code executes in ordinary shell, Python, and Node processes.
A missing broker file previously caused silent degradation.
The placeholder directories add no capabilities.

*c) Why we do it and what the advantages are.*
The shims carry safe-delete and policy hooks.
Copying the missing broker files restores the intended vendor behavior.
Creating the PATH directories removes dead entries.


### 5.12. Image environment variables are centralized (low)
*a) What we do.*
All image `ENV` declarations are at the top of the Dockerfile.
`start_session.sh` uses `${VAR:-default}` for image-provided variables.
`HOME`, `USER`, `LOGNAME`, and `SHELL` remain fixed to the session user.
`GDK_PIXBUF_MODULEDIR` is detected at runtime.

*b) Security implication.*
Build and runtime see the same declared settings.
Downstream images can override selected values.
The session user identity cannot be inherited from root by mistake.

*c) Why we do it and what the advantages are.*
Central declarations reduce configuration drift.
Defaults keep the script usable when a value is missing.
Runtime detection avoids pinning package-versioned paths.


### 5.13. Build-time and post-build verification guard regressions (low)
*a) What we do.*
The Docker build verifies commands, packages, paths, modes, capabilities, environment markers, runtime aliases, venv tooling, npm prefix, and version reporting.
The GitHub Actions workflow repeats verification in a fresh container.

*b) Security implication.*
Verification detects regressions in security-relevant setup.
It is not a sandbox and does not prove end-to-end policy enforcement.
ACP control-plane and background execution checks remain informational skips.

*c) Why we do it and what the advantages are.*
The checks catch broken launch flags, wrong file modes, missing capabilities, and runtime drift.
They make build failures explicit instead of producing a broken image.


### 5.14. Timezone data and shared memory are deliberately minimal (informational)
*a) What we do.*
The run scripts mount `/etc/localtime` and `/etc/timezone` read-only.
They set `--shm-size=1g`.

*b) Security implication.*
Only read-only host time configuration is exposed.
Shared memory is scoped to the container.

*c) Why we do it and what the advantages are.*
Read-only mounts provide correct timestamps without host write access.
A larger shared memory segment avoids GUI and browser stability problems.


### 5.15. Failed approaches and the reasons we abandoned them
We tried to make Bubblewrap work with setuid support.
We built a special Bubblewrap version with `-Dsupport_setuid=true`.
We installed it as `root:root 4755`.
That path required mode `4755` and special runtime handling.
It still did not make the nested namespace sandbox reliable.
We removed the setuid helper and returned to the distribution package at mode `0755`.

We tried to supply more Linux capabilities to the session.
We added `SYS_ADMIN`, `NET_ADMIN`, `SYS_PTRACE`, and a long list of ambient capabilities.
We also added matching `--cap-add` flags to `docker run`.
Bubblewrap still failed because the decisive blocker was the unavailable user namespace.
Each additional capability increased the security cost without fixing the problem.
We removed all extra capabilities.

We tried the Minijail backend.
It either failed during mount setup with exit code 251 or degraded without the namespace layer.
It did not provide a working alternative to Bubblewrap.
We selected `WB_SANDBOX_BACKEND=bwrap` instead.

We tried to disable the CLI sandbox with environment variables.
The WorkBuddy binary forced the sandbox variable back to `1`.
Environment overrides alone did not disable the sandbox.
We therefore rejected that approach.

We tried to patch `app.asar` to disable the sandbox binary assignment.
The patch was version-dependent and fragile.
The original 4 GiB `RLIMIT_AS` problem disappear for unclear reasons, most likely due to an upstream change.
The patch became obsolete and was removed.
However, notice that the 4 GiB `RLIMIT_AS` crashed MCP servers and broke tools that reserve large address ranges.
That was the worst failure encountered in this project.

We tried to run the GUI without `--no-sandbox`.
The `chrome-sandbox` helper at mode `0755` aborted with a SUID-helper error.
The helper at mode `4755` got past that check but Chromium's zygote failed with namespace `EPERM`.
We kept `--no-sandbox` and the non-setuid helper.

We tried bridge networking.
The GUI failed with `Missing X server or $DISPLAY`.
Restoring `--network host` made the same image work.
We therefore kept host networking as the default.
We did not find a constant and automatically constructable replacement that preserves the GUI.

We tried fixed tool version labels in scripts.
Future Python or Node versions would have broken those paths and checks.
We replaced them with dynamic detection and `${VAR:-default}` fallbacks.
Verifier scripts keep hard-coded expectations only where they are intentional regression guards.


### 5.16. Known tool and probe limitations
*a) What we do.*
We keep `wget`, `curl`, the sandbox CLI, and the MCP test patterns with their upstream behavior.
We use shorter client deadlines and progress logging for MCP probes.
We document limitations instead of changing vendor tools.

*b) Security implication.*
These limitations do not weaken the container boundary.
They can produce confusing failures if they are mistaken for image defects.

*c) Why we do it and what the advantages are.*
`wget` does not support `file://` URLs in this build.
Use HTTP URLs with `wget` and `file://` URLs with `curl`.
The shell tool blocked a direct `sandbox-cli --help` probe with `SIGTERM` and without a retryable resource.
WorkBuddy itself starts `sandbox-cli` internally with an IPC configuration.
This does not affect installed MCP servers.
The audit's Python and Node stdio MCP servers completed their full protocol checks.
Direct `sandbox-cli` invocation is an unsupported debugging path in this setup.
Use log-based sandbox tracing instead.
The first Node MCP client run once hit a 120000 ms tool timeout.
An immediate rerun with shorter deadlines and progress logging succeeded.
These observations are compatibility notes rather than functional failures.


## 6. License
Copyright (C) 2026 [Thomas Weise](https://thomasweise.github.io) (汤卫思教授)

Dr. [Thomas Weise](https://thomasweise.github.io) (see [Contact](#7-contact)) holds the copyright of these scripts.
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


## 7. Contact
If you have any questions or suggestions, please contact
Prof. Dr. [Thomas Weise](https://thomasweise.github.io) (汤卫思教授) of the
School of Artificial Intelligence and Big Data ([人工智能与大数据学院](http://www.hfuu.edu.cn/aibd)) at
[Hefei University](http://www.hfuu.edu.cn/english) ([合肥大学](http://www.hfuu.edu.cn)) in
Hefei, Anhui, China (中国安徽省合肥市) via
email to [tweise@hfuu.edu.cn](mailto:tweise@hfuu.edu.cn) with CC to [tweise@ustc.edu.cn](mailto:tweise@ustc.edu.cn).
