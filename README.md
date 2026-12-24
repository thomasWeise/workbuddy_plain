[![https://thomasweise.github.io](https://shields.io/badge/home-thomasweise.github.io-009000)](https://thomasweise.github.io)

# A plain WorkBuddy Docker image.


## Table of Contents
- [1. Introduction](#1-introduction)
- [2. Tools Provided by this Image](#2-tools-provided-by-this-image)
- [3. Run the Image](#3-run-the-image)
- [4. Usage](#4-usage)
- [5. Security and Capability Notes](#5-security-and-capability-notes)
- [1. Introduction](#1-introduction)
- [2. Tools Provided by this Image](#2-tools-provided-by-this-image)
- [3. Run the Image](#3-run-the-image)
- [4. Usage](#4-usage)
- [5. Security and Capability Notes](#5-security-and-capability-notes)
- [6. Exporting and Importing Historical Data](#6-exporting-and-importing-historical-data)
- [7. License](#7-license)
- [8. Contact](#8-contact)


## 1. Introduction
This is a plain [Docker](https://www.docker.com) image of the [WorkBuddy](https://www.workbuddy.cn) agent based on [Ubuntu](https://ubuntu.com) [Linux](https://thomasweise.github.io/tags/linux).
You can find the image at [`ghcr.io/thomasweise/workbuddy_plain`](https://github.com/thomasWeise/workbuddy_plain/pkgs/container/workbuddy_plain).
More is explained in this [blog post](https://thomasweise.github.io/posts/2026-11-30-workbuddy-docker-containers).
*[Jump to "quick start"](#3-run-the-image).*

**This project is not affiliated with or supported by Tencent or WorkBuddy.
This is an unofficial Docker image.
It is not endorsed or supported by Tencent or WorkBuddy.**

By putting WorkBuddy into a Docker container, we can develop images where all the software and tools that WorkBuddy needs are installed together in a consistent image.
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

**Before you start:**
You need an Ubuntu Linux host with working [rootless Docker](https://thomasweise.github.io/posts/2026-11-17-installing-rootless-docker-on-ubuntu-in-china) and an X11 desktop session.
You need a WeChat account for the WorkBuddy login.
You need enough disk space for the image and network access for the first download and for package installation.

**Typical use cases:**
- Run the WorkBuddy desktop agent without installing its full dependency stack on the host.
- Let WorkBuddy edit a [selected host folder through `/w`](#33-sharing-files-with-workbuddy) while its own configuration and sessions stay in separate volumes.
- Develop and run Python or Node.js code using the shared `venv` and `npm` prefix.
- Use Git, Firefox, curl, wget, OpenSSH, jq, ripgrep, and archive tools from inside the container.
- Build specialized downstream images such as `workbuddy_cs`.
- Do not treat this image as a strong sandbox for untrusted code or as a multi-user isolation boundary.


## 2. Tools Provided by this Image
Our image offers a selection of pre-installed tools.


### 2.1. Programming Languages
[Python&nbsp;3](https://thomasweise.github.io/programmingWithPython) is installed, with a local virtual environment in `/home/user/venv`.
As one of the most-used programming languages, Python offers a wide range of tools for creating programs.
You can use [virtualenv](https://virtualenv.pypa.io) to create additional isolated environments,
[pip](https://pypi.org/project/pip) install packages, and
[setuptools](https://setuptools.pypa.io) and [wheel](https://wheel.readthedocs.io) to build installable packages,

[Node.js](https://nodejs.org) (`node`) and [npm](https://www.npmjs.com) (`npm`) are available as well.
Use [JavaScript](https://developer.mozilla.org/en-US/docs/Web/JavaScript) with Node.js to run programs outside a browser, build command-line tools and services, execute project scripts, and install JavaScript packages from npm.
This provides a working environment for general JavaScript and Node.js software development,
including package management through project-local `node_modules` directories.
Use the container's [Firefox](https://www.mozilla.org/firefox) browser if JavaScript must be tested in a browser context.
The current image uses Python&nbsp;3.14 and Node.js&nbsp;24.19, but the exact resolved versions are recorded in `/home/user/workbuddy_plain_versions.md`.


### 2.2. Web
The container's default browser is [Firefox](https://www.mozilla.org/firefox).
Use [Git](https://git-scm.com) to clone repositories, manage source history, and inspect changes.
WorkBuddy can expose common Git operations to the agent through `mcp-server-git`.
Use [curl](https://curl.se) for flexible HTTP/HTTPS requests and API calls, and [wget](https://www.gnu.org/software/wget) for straightforward recursive downloads and source archives.
[OpenSSH](https://www.openssh.org) is installed to support secure connections.


### 2.3. Command Line Tools
For compressing and uncompressing files, we have `tar`, `xz`, `gzip`, `7z`, `7za`, `7zr`, `zip`, and `unzip`.
For comparing text files, `diffutils` is available, and `patch` can apply differences to files.
SVG graphics support is provided by `librsvg`.
Use `jq` for JSON querying and processing in shells and verifier scripts.
Use ripgrep (`rg`) for fast recursive text search.
The few Python packages preinstalled in `/home/user/venv` include `numpy` and `requests`.


### 2.4. PDFs, Office Documents, and Text Recognition
Use [Poppler](https://poppler.freedesktop.org) (`pdftoppm`, `pdftotext`, `pdfinfo`, `pdfimages`), [Ghostscript](https://www.ghostscript.com), and [qpdf](https://qpdf.sourceforge.io) to inspect, render, extract text from, transform, and repair PDF output.
Use [LibreOffice Writer](https://www.libreoffice.org) to open and convert Word documents and other text-document formats in headless mode.
Use [Tesseract OCR](https://github.com/tesseract-ocr/tesseract) with English, Simplified Chinese, and German language data to turn images and scanned PDFs into searchable text.
The Python venv also includes [pdfplumber](https://github.com/jsvine/pdfplumber), which supplies detailed text and table extraction to the `workbuddy-pdf` replacement.
These tools also back our [drop-in replacements for missing WorkBuddy CLI components](#514-drop-in-replacements-for-missing-workbuddy-cli-components).


### 2.5. WorkBuddy Skills and Plugins
Built-in skills are supplied by the WorkBuddy runtime and need no extra installation.
The document suites are supplied as built-in plugins and their accompanying skills.
Use `workbuddy-pdf` to read, summarize, search, and visually check PDFs.
Use `workbuddy-docx` to create and format Word reports and theses.
Use `tdoc-orchestrator` to convert documents into formatted DOCX deliverables.
Use `workbuddy-local-office-edit` to edit local Office and WPS files through the editor SDK.
Use `workbuddy-pptx` to create slide decks from outlines and data.
Use `workbuddy-sheetagent` to read, analyze, and write spreadsheets.
The build applies a small deduplication fix so `search_data` does not return duplicate rows; its regression test is installed at `/usr/local/libexec/wb-tests/sheetagent.sh` and runs during build and post-build verification.
Use `tencent-xmind` to create and edit mind maps.
Use `library` to organize notes, documents, tables, and saved pages in WorkBuddy spaces.
Use `skill-creator` to author new skills.
Use `marketplace-skill-installer` to search for and install skills from the marketplace.
Use `recommend-connectors` to find external services when a task needs one.
Use `recommend-experts` to find specialist roles when a task needs them.
Use `buddy-image-processing` to clean up and transform existing images.
Use `buddy-multimodal-generation` to route image, video, and 3D generation requests.

Two built-in document components rely on Linux command-line parts that are absent or incomplete in the original WorkBuddy package.
We explain how we reroute them in [Section&nbsp;5.14](#514-drop-in-replacements-for-missing-workbuddy-cli-components).


## 3. Run the Image
You can either run this image via the [provided script](#31-run-it-via-provided-script) or [manually](#32-run-it-by-hand-from-the-shell).
The former has several advantages.
In [Section&nbsp;3.3](#33-sharing-files-with-workbuddy), we explain how data and files can be shared between the host computer and WorkBuddy.
Either way, after starting the container, you can log in as described in [Section&nbsp;4.1](#41-logging-in).
After that, you can use WorkBuddy as discussed in [Section&nbsp;4.2](#42-using-workbuddy).

**Quick start:**

```bash
curl -fsSLO https://thomasweise.github.io/workbuddy_plain/workbuddy_plain_run.sh
chmod +x workbuddy_plain_run.sh
./workbuddy_plain_run.sh /path/to/shared/folder
```

The script downloads the image, enables X11 access, creates the shared folder if needed, and starts WorkBuddy.
Replace `/path/to/shared/folder` with the host folder that you want to share with WorkBuddy.
This [host folder is mounted](/workbuddy_cs/#33-sharing-files-with-workbuddy) at `/workspace` inside the container.
The shortcut `/w` points to the same place.
WorkBuddy keeps its own configuration and sessions in separate named volumes, so use `/workspace` or `/w` when you want a file to appear on the host.

**Connection Issues:**
If your internet connection is unstable, it may take a few attempts to download the image.
The image is not small.
The download only happens during the first launch of the image&nbsp;(or if you update it later on), though.
Our [script-based execution](#31-run-it-via-provided-script) automatically attempts a domestic Chinese mirror if the first download fails.
If you experience connection issues, you can combine the [script-based execution](#31-run-it-via-provided-script) with our [`tryForever.sh`](https://thomasweise.github.io/posts/2026-03-09-repeating-until-success-linux) shell script.


### 3.1. Run it via provided script
Under Ubuntu Linux, you can run the container with the script [`workbuddy_plain_run.sh`](https://thomasweise.github.io/workbuddy_plain/workbuddy_plain_run.sh).
If the container image is not yet downloaded to your machine, this script will automatically download it.
Moreover, if the direct download from GitHub/GHCR fails, it will automatically attempt a domestic Chinese mirror.
This script will take three optional parameters:

- The directory to [mount into WorkBuddy](#33-sharing-files-with-workbuddy), by default `"/tmp/workbuddy"`.
  This folder will be created if it does not exist.
  You can point this to some folder with data in it that you want to share.
  The default setting just uses a temporary folder, where nothing important should be stored.
  But you may also choose to mount a folder of a permanent nature.
  No host-side `chmod` is required; the container handles access as described in [Section&nbsp;3.3](#33-sharing-files-with-workbuddy).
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
  -e DISPLAY="$DISPLAY" \
  -v /tmp/.X11-unix:/tmp/.X11-unix \
  -v /path/to/folder/you/want/to/mount/into/image:/workspace \
  -v /etc/localtime:/etc/localtime:ro \
  -v /etc/timezone:/etc/timezone:ro \
  "ghcr.io/thomasweise/workbuddy_plain:latest"
```

**Notice:** This simple execution command does not take care of storing WorkBuddy's session/history/configuration data in additional volumes.
These data are stored in the writable layer of the container.
If you move to another version of our images, that data will be lost.
The scripts should be able to save the data.


### 3.3. Sharing files with WorkBuddy
The directory supplied as the first parameter to the script&mdash;or the host path used in the manual `docker run` command&mdash;is bind-mounted at `/workspace` inside the container.
The image also provides the shortcut `/w` and the legacy `/home/user/workbuddy-data` as symlinks to `/workspace`.
This directory is meant for exchanging files with the host.
It is not WorkBuddy's internal session directory:
WorkBuddy still keeps configuration under `/home/user/.workbuddy` and session workspaces under `/home/user/WorkBuddy`, which are separate named volumes in the script-based launch.

To let WorkBuddy read your files, refer to absolute paths under `/workspace` (or `/w`) in your prompt.
To make generated files appear in the mounted host folder, explicitly instruct WorkBuddy to write there, e.g., "save the result as `/w/result.txt`".
If no path is given, WorkBuddy writes into its own session workspace under `/home/user/WorkBuddy`, and those files will not appear on the host.
Likewise, tools that accept file paths should be given absolute `/w/...` paths when their output should be shared.
The launcher does not change WorkBuddy's internal project directory.

Permissions are handled inside the container.
An internal filesystem watchdog script recursively grants `a+rwx` to `/workspace` and logs every path whose mode actually changes to the session output.
It then watches for `create`, `moved_to`, `close_write`, and `attrib` events and repeats the grant for new or modified paths.
Symbolic links are skipped so that a link inside the workspace cannot be used to change a target outside it.
No host-side `chmod` is required, and no global `umask` is changed, so WorkBuddy's internal files keep their normal permissions.

If files created later by another host user remain inaccessible, then that user's UID is probably outside the UID range mapped into the rootless container.
The watchdog logs such failures instead of hiding them.
In that case, create the files as the user who launched the container, adjust their ownership/permissions on the host, or use a host-side ACL for that one directory.

Check the session log for `inotifywait is not installed` or `filesystem watchdog not found or not executable`: in either case, only the initial permission pass may run, or none at all.

Hard links are a final edge case:
Changing the mode of a hard-linked file inside `/workspace` also changes the same inode under any other name on the host.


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
<img src="https://thomasweise.github.io/workbuddy_plain/images/workbuddy_example_1.png" style="width:80%;border:2px solid black;border-radius:8px" alt="Here I instruct WorkBuddy to create a simple Python file, run it, and store its output in the mounted folder."/>
<figcaption>Here I instruct WorkBuddy to create a simple Python file, run it, and store its output in the mounted folder.</figcaption>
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

The strongest remaining issues are

- [host networking](#51-host-network-namespace-sharing-high),
- [X11 access](#52-x11-display-access-is-deliberately-broad-high),
- the disabled [Electron sandbox](#53-electrons-sandbox-is-disabled-for-container-use-high), and
- the degraded [CLI sandbox](#54-workbuddys-cli-sandbox-degrades-to-seccomp-only-supervision-high).

The remaining settings and trade-offs are

- [no session capabilities](#55-no-linux-capabilities-are-handed-to-the-session-medium),
- [root startup](#56-root-startup-and-profile-preparation-are-followed-by-privilege-dropping-medium),
- [shared directories](#57-the-shared-workspace-is-made-permissive-by-a-container-side-watchdog-medium),
- [shared language environments](#58-workbuddy-uses-system-runtimes-and-user-owned-language-environments-medium),
- [loopback proxy bypass](#59-loopback-traffic-bypasses-workbuddys-http-proxy-low),
- [runtime shims](#510-runtime-shims-and-broker-files-are-part-of-the-policy-layer-low),
- [centralized environment](#511-image-environment-variables-are-centralized-low),
- [verification](#512-build-time-and-post-build-verification-guard-regressions-low),
- [timezone and shared memory](#513-timezone-data-and-shared-memory-are-deliberately-minimal-informational),
- [drop-in CLI replacements](#514-drop-in-replacements-for-missing-workbuddy-cli-components),
- [sandbox-aware archive wrappers](#515-sandbox-aware-tar-and-gzip-wrappers-low),
- [failed approaches](#516-failed-approaches-and-the-reasons-we-abandoned-them), and
- [known limitations](#517-known-tool-and-probe-limitations).

Additionally, we include scripts for [logging and patching](#518-tools-for-patching-and-building) in the image that are also used by downstream containers and unify the log format and patching methodology.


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


### 5.6. Root startup and profile preparation are followed by privilege dropping (medium)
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


### 5.7. The shared workspace is made permissive by a container-side watchdog (medium)
*a) What we do.*
The run scripts mount the shared host directory at `/workspace` and create it if it does not exist.
`/w` and `/home/user/workbuddy-data` are compatibility symlinks to `/workspace`.
Before `start_session.sh` drops privileges, it starts `filesystem_watchdog.sh` as root.
The watchdog recursively applies `a+rwx` to `/workspace`, logging each actual mode change, and then watches for `create`, `moved_to`, `close_write`, and `attrib` events to repeat the grant for later changes.
It never follows symbolic links.
The named volumes for `.workbuddy` and `WorkBuddy` are not touched by the watchdog.

*b) Security implication.*
Every file and directory inside the shared workspace becomes readable, writable, and executable by any user or process that can reach that host directory.
Ownership is not changed, and no rights are granted outside the selected tree, but this is still a broad permission grant inside that tree.
With rootless Docker, files owned by host UIDs outside the mapped range may not be chmod-adjusted; the watchdog logs those failures.
Hard links from the workspace to names outside it share the same inode, so changing a mode inside the workspace also affects the outside name.
The persistent volumes remain separate but still contain configuration and session data and should be treated as sensitive.

*c) Why we do it and what the advantages are.*
This avoids UID mismatches between the host and the container and lets both sides edit files created by the other.
Moving the permission handling from the host script into the container removes the need for host-side `chmod`, ACL tools, or a global `umask 000`, which would have affected WorkBuddy's internal files too.
Logging each real change makes the permission policy observable in the session output.
If a stricter policy is desired, the watchdog can be disabled by making `/usr/local/bin/filesystem_watchdog.sh` non-executable; `start_session.sh` will log that it is unavailable.


### 5.8. WorkBuddy uses system runtimes and user-owned language environments (medium)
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


### 5.9. Loopback traffic bypasses WorkBuddy's HTTP proxy (low)
*a) What we do.*
The image sets `NO_PROXY` and `no_proxy` for `localhost`, `127.0.0.1`, and `::1`.
`start_session.sh` forwards those values with defaults.

*b) Security implication.*
Local requests are not routed through WorkBuddy's HTTP proxy.
This reduces accidental disclosure of local API traffic to the proxy process.

*c) Why we do it and what the advantages are.*
The self-test found that `curl` sent localhost requests through the proxy and returned a proxy-generated body with exit code zero.
The loopback bypass avoids silent false success.


### 5.10. Runtime shims and broker files are part of the policy layer (low)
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


### 5.11. Image environment variables are centralized (low)
*a) What we do.*
All image `ENV` declarations are at the top of the Dockerfile.
`start_session.sh` uses `${VAR:-default}` for image-provided variables.
`HOME`, `USER`, `LOGNAME`, and `SHELL` remain fixed to the session user.
`GDK_PIXBUF_MODULEDIR` is detected at runtime.
The shared workspace roots are declared once as `WORKBUDDY_WORKSPACE_ROOTS=/workspace:/home/user/WorkBuddy`.
Derived images and their MCP servers read this variable instead of repeating the root list.
Build-only values such as `WORKBUDDY_PATCHES_DIR` are declared as `ARG`, not `ENV`, so they never become part of the runtime image.
BuildKit still exports `ARG` values into the environment of a `RUN` step, so `start_session.sh` additionally drops `WORKBUDDY_PATCHES_DIR` with `env -u` before launching the dbus session.

*b) Security implication.*
Build and runtime see the same declared settings.
Downstream images can override selected values.
The session user identity cannot be inherited from root by mistake.

*c) Why we do it and what the advantages are.*
Central declarations reduce configuration drift.
One workspace-root declaration removes the drift risk between an MCP configuration and its verifiers.
Defaults keep the script usable when a value is missing.
Runtime detection avoids pinning package-versioned paths.


### 5.12. Build-time and post-build verification guard regressions (low)
*a) What we do.*
The Docker build verifies commands, packages, paths, modes, capabilities, environment markers, runtime aliases, venv tooling, npm prefix, and version reporting.
It also runs `patch_sh_tests.sh`, which covers every control-flow branch of the shared patcher, and asserts that only the two shared helpers are baked into the image.
It also runs the `workbuddy-sheetagent` deduplication regression against the patched plugin.
The GitHub Actions workflow repeats verification in a fresh container.

*b) Security implication.*
Verification detects regressions in security-relevant setup.
It is not a sandbox and does not prove end-to-end policy enforcement.
ACP control-plane and background execution checks remain informational skips.

*c) Why we do it and what the advantages are.*
The checks catch broken launch flags, wrong file modes, missing capabilities, and runtime drift.
They make build failures explicit instead of producing a broken image.


### 5.13. Timezone data and shared memory are deliberately minimal (informational)
*a) What we do.*
The run scripts mount `/etc/localtime` and `/etc/timezone` read-only.
They set `--shm-size=1g`.

*b) Security implication.*
Only read-only host time configuration is exposed.
Shared memory is scoped to the container.

*c) Why we do it and what the advantages are.*
Read-only mounts provide correct timestamps without host write access.
The 1 GiB shared memory segment avoids GUI and browser stability problems.


### 5.14. Drop-in replacements for missing WorkBuddy CLI components
*a) What we do.*
The WorkBuddy PDF skill expects an external `pdf-cli` executable, but this WorkBuddy build ships no Linux artifact for it.
We install our drop-in replacement `/usr/local/bin/workbuddy-pdf` and symlink it into `/home/user/.workbuddy/external-packages/pdf-cli/workbuddy-pdf`.
The replacement is a Bash script with small Python helpers.
It uses `pdfplumber` from `/home/user/venv` for table extraction and as a text and structure fallback before OCR.
The Poppler-based text, structure, and table paths remain as fallbacks when `pdfplumber` is unavailable or finds no usable tables.

The `workbuddy-docx` format-extract skill expects `dist/cli.cjs`, but this file is missing from the shipped `.deb`.
We install our drop-in replacement `/usr/local/bin/workbuddy-format-extract` and a small Node shim at that missing path.
The Python CLI uses LibreOffice Writer in headless mode, extracts embedded images, and emits the semantic HTML expected by the existing skill.
The Node shim only forwards arguments to that CLI using built-in Node modules.
The build checks that every path it writes is absent before installing the replacements.
The post-build verifier also rejects bundled Linux PDF CLI candidates, which would otherwise take precedence over our `PATH` fallback.
If a future WorkBuddy version ships any of these components, the build fails instead of overwriting a vendor file or silently using a vendor CLI.

*b) Security implication.*
We deliberately reroute two vendor skill calls to code that we control.
The replacement code runs with the same unprivileged `user` account and the same WorkBuddy policy layer as the original CLI calls would use.
It performs no network access and needs no credentials.
It writes only to caller-specified output locations and temporary directories.
It does parse user-supplied [PDF and DOCX files](#24-pdfs-office-documents-and-text-recognition) with Poppler, qpdf, Tesseract, and LibreOffice, so those inputs remain untrusted data handled by third-party parsers.
The new files do not change WorkBuddy's approval rules, denied paths, or broader sandbox behavior.

*c) Why we do it and what the advantages are.*
Without these shims, the two shipped skills advertise capabilities whose command-line components are unavailable on Linux.
Replacing the command at the expected path preserves the vendor skill metadata and lets WorkBuddy call the skills in the normal way.
We prefer this over patching `SKILL.md` or vendoring upstream code because it keeps the workaround local, small, and easy to audit.
The PDF replacement covers text, layout text, structure JSON, tables, rendered pages, embedded images, passwords, and OCR fallback.
The format-extract replacement covers single and batch DOCX conversion, embedded images, CSS cleanup, and the original `assess` checks.
Its HTML is a semantic LibreOffice-based approximation rather than a byte-identical clone of the missing upstream CLI.
No additional Python packages, Node modules, or bindings are required beyond the tools already described in [Section&nbsp;2.4](#24-pdfs-office-documents-and-text-recognition).


### 5.15. Sandbox-aware tar and gzip wrappers (low)
*a) What we do.*
`resources/fix_sandbox_tools.sh` runs as `user` during the image build.
It installs tiny launchers at `/home/user/.local/bin/tar` and `/home/user/.local/bin/gzip`.
The image places `/home/user/.local/bin` first on `PATH`, so these launchers take precedence over the system commands.
The installer copies the unpatched `/usr/bin/tar` and `/usr/bin/gzip` binaries to `/home/user/.local/libexec/wb-sandbox-tools`.
It verifies that the copies are byte-identical to the originals.
It also installs `sandbox_tar_wrapper.py` and `sandbox_gzip_wrapper.py` in that private `libexec` directory.
The launchers export `WB_REAL_TAR` and `WB_REAL_GZIP` for those copies and then execute the Python wrappers.
The tar wrapper resolves every `-C` target.
It accepts targets inside `$HOME`, `/workspace`, `/w`, and `/tmp`, or inside the roots named by `WB_SANDBOX_ALLOWED_ROOTS`.
It rejects other targets before calling the real binary and returns exit code 2.
For extraction, it lists the archive members and rejects absolute member names and names containing a `..` path component.
It makes a relative archive operand absolute before changing the working directory.
It then passes the remaining arguments to the copied real `tar`.
If the real tar reports exit code 2 after extraction, but every listed member exists at the requested destination, the wrapper returns 0.
The gzip wrapper calls the copied real `gzip` with standard output passed through and standard error captured.
It converts exit code 2 to 0 only for a compression call that did not request decompression or standard output and that produced a non-empty `<operand>.gz` file.
The build installer and the post-build verifier check the launcher markers, script shebangs, command versions, archive round trips, and a rejected `-C /etc` extraction.
`record_versions.sh` records the wrapper paths in the Archive Tools section.

*b) Security implication.*
The tar wrapper prevents the common accidental or malicious pattern of extracting into an unrelated system directory with `-C /etc`.
It also blocks archive members that try to write by absolute path or by upward traversal.
The destination check is performed after symlink resolution, so a symlink under an allowed root cannot be used to smuggle the target outside it.
The wrapper does not claim to make arbitrary archives safe.
It does not inspect symlink or hard-link payloads beyond their member names.
It also does not validate the current working directory when no `-C` is supplied.
The gzip normalization suppresses a misleading failure only in the narrow case where the output file exists and is non-empty.
That case may also suppress a gzip warning in standard error.
All other gzip outputs and exit codes remain unchanged.

*c) Why we do it and what the advantages are.*
WorkBuddy's CLI sandbox degrades to seccomp-only supervision in this container, so shell policy shims remain the practical place to guard dangerous archive behavior.
The real archive programs are left unmodified and byte-checked.
The wrappers only add argument validation and exit-code normalization.
We install them in the user's private `PATH` rather than replacing `/usr/bin/tar` or `/usr/bin/gzip`, so downstream images and system package maintenance keep the normal binaries.
The false exit code 2 was an observed host/sandbox interaction.
Ignoring it unconditionally would hide real failures.
The wrapper therefore accepts it only when the extraction produced the expected members or compression produced non-empty output.
The checks are deterministic and fail the build if a wrapper or command path disappears.


### 5.16. Failed approaches and the reasons we abandoned them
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
The original 4 GiB `RLIMIT_AS` problem disappeared for unclear reasons, most likely due to an upstream change.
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
We did not find a constant and automatically constructible replacement that preserves the GUI.

We tried fixed tool version labels in scripts.
Future Python or Node versions would have broken those paths and checks.
We replaced them with dynamic detection and `${VAR:-default}` fallbacks.
Verifier scripts keep hard-coded expectations only where they are intentional regression guards.


### 5.17. Known tool and probe limitations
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


### 5.18. Tools for Patching and Building
*a) What we do.*
We bake two shared build helpers into the `workbuddy_plain` image so that this image and every derived image can use them during their own builds.
They are `common.sh` and `patch.sh`.
Both are copied into `/usr/local/libexec/workbuddy-build/` rather than bind-mounted, so derived images inherit them without duplicating the files.
The image declares `WORKBUDDY_COMMON_SH=/usr/local/libexec/workbuddy-build/common.sh` and `WORKBUDDY_PATCH_SH=/usr/local/libexec/workbuddy-build/patch.sh`.
Patch assets are deliberately not baked into the image.
They are bind-mounted at `/tmp/resources/patches` for the duration of the build and are gone once the build step commits.
`WORKBUDDY_PATCHES_DIR` is a build `ARG` defaulting to `/tmp/resources/patches`, so it never becomes part of the runtime environment.
A derived image declares its own `WORKBUDDY_PATCHES_DIR` pointing at its own bind-mounted patch assets.

`common.sh` is meant to be sourced at the top of a build script, a Dockerfile `RUN` step, a runtime launcher, or a verification script.
It enables strict Bash mode (`pipefail`, `errtrace`, `nounset`, `errexit`) and provides the standard helpers `ts` for a canonical timestamp, `log` for dated status output, and `fail` for dated error output followed by `exit 1`.
It also provides `venv_site`, which resolves the `purelib` directory of the active `${VIRTUAL_ENV}` and fails fast if that venv is missing, `require_writable`, which checks that a target file exists and is writable under the current permissions, `assert_missing`, which fails fast if any of the given paths exists as a file or symlink, `github_proxy_url`, which prepends `${GITHUB_PROXY:-}` to a URL, and `git_clone`, which clones a GitHub repository with shallow depth, proxy fallback and post-clone verification.
`venv_site` accepts an optional interpreter path as its argument, defaulting to `${VIRTUAL_ENV}/bin/python3`, so callers that use a different interpreter can obtain its site directory too.
Finally, it provides the step-reporting helpers `print_summary`, `on_err`, `run_step`, and `skip_step`, which share the `CURRENT_STEP`, `PASSED_STEPS`, and `SKIPPED_STEPS` state of the build and inner verifiers.
A script uses it like this:

```bash
COMMON_SH="${WORKBUDDY_COMMON_SH:-/usr/local/libexec/workbuddy-build/common.sh}"
# shellcheck source=/dev/null
source "$COMMON_SH"
log "Starting step."
require_writable "$TARGET"
assert_missing "$TARGET_NEW"
```

`git_clone URL [TARGET] [--branch BRANCH] [--expect REL_PATH ...] [--label LABEL]` always clones with `--depth 1` and writes to an explicit target directory.
When `TARGET` is omitted, the helper derives it from the last path segment of `URL` after stripping a trailing `.git` suffix.
The caller must pass the bare upstream GitHub URL; `git_clone` itself calls `github_proxy_url` when `GITHUB_PROXY` is non-empty.
It tries the proxied URL first, then falls back to the direct URL if the proxy attempt fails or produces an incomplete tree.
Non-GitHub URLs are cloned directly without a proxy prefix, and an empty `GITHUB_PROXY` causes a single direct attempt.
Between attempts the helper removes only a target directory that it created, and it fails fast if the target already exists before the first attempt.
After each attempt it verifies that `TARGET/.git` exists and that every `--expect` path is a non-empty file.
It sets `GIT_TERMINAL_PROMPT=0` and low-speed limits so a stalled proxy does not hang the build, and it logs every attempt and the final result through `log` and `fail`.

Both this image's Dockerfile and the derived `workbuddy_cs` Dockerfile set `SHELL ["/bin/bash", "-c"]` and source `/usr/local/libexec/workbuddy-build/common.sh` at the start of every `RUN` step.
They call `log` for dated progress messages and `assert_missing` before installing drop-in replacements, instead of duplicating those helpers inline.
`patch.sh` itself sources `common.sh` as well, so `log`, `fail`, and strict mode have a single definition across the build.
The runtime scripts (`start_session.sh`, `start_workbuddy.sh`, `use_system_runtimes.sh`, `filesystem_watchdog.sh`), the installer and deduplication scripts, and the verification scripts all source `common.sh` too, so strict mode and `log` are defined once for the entire image.
`start_session.sh` forwards only `WORKBUDDY_COMMON_SH` through `setpriv` into the session environment so inner runtime scripts can resolve the shared helper.
It removes `WORKBUDDY_PATCHES_DIR` with `env -u`, because patching happens only during the image build and never inside the dbus session: BuildKit exports the `ARG` into every `RUN` step, so without the explicit removal the build-time verification session would inherit it.
`WORKBUDDY_PATCH_SH` is not listed in that forwarding block but remains available as an image `ENV`, which the inner verifier uses to exercise the baked helper.
The verifiers unify their logging and step reporting through `common.sh` while keeping their own failure handling; they call `unset -f fail` after sourcing so that sourced test modules retain their original `fail` semantics.

`patch.sh` applies exactly one exact-string or regex replacement to one target file and verifies the result byte-for-byte.
Its interface is:

```text
patch.sh TARGET ANCHOR_FILE REPLACEMENT_FILE MODE [OPTIONS]
```

`TARGET`, `ANCHOR_FILE`, and `REPLACEMENT_FILE` are explicit absolute paths.
The file names are only human-readable labels and are never used to infer a target path.
`MODE` is mandatory and must be exactly one of `--include-trailing-newline` or `--omit-trailing-newline`.
An editor may add a trailing newline to any text-based file, so the flag decides the final newline state of the anchor and the replacement while preserving deliberate trailing blank lines.
For regex anchors, trailing newlines are stripped without adding one, because regex patterns use `\n` escapes and must not gain a literal trailing newline.

The optional flags are:
`--anchor-is-regex` treats the anchor as a Python regular expression.
`--replacement-is-regex` enables regex backreferences such as `\g<indent>` in the replacement and requires `--anchor-is-regex`.
`--regex-dotall` enables `re.DOTALL` when compiling the regex anchor.
`--expected-count N` requires the anchor to occur exactly `N` times, with a default of `1`.
`--marker MARKER` lets a rerun recognize an already-applied patch when the anchor is gone but the marker is present.
`--label LABEL` sets the name used in log messages, defaulting to the target's basename.
`-h` or `--help` prints the usage summary.
`patch.sh` needs only `python3` and `bash`, and `common.sh` needs only `bash` and `date`, so no extra packages are required.

A typical call, taken from `fix_sheetagent_mcp.sh`, looks like this, where `ANCHOR_FILE` and `REPLACEMENT_FILE` expand to absolute paths under `WORKBUDDY_PATCHES_DIR`:

```bash
/bin/bash "$PATCH_SH" \
  "$copy" \
  "$ANCHOR_FILE" \
  "$REPLACEMENT_FILE" \
  --omit-trailing-newline \
  --marker "$MARKER" \
  --label "sheetagent find dedupe: $copy" \
  || fail "patch failed: sheetagent find dedupe: $copy"
```

*b) Security implication.*
`patch.sh` runs only during the image build, not in the WorkBuddy session.
`common.sh` is also sourced by runtime and verification scripts, but it only defines shell functions and strict mode; it does not alter capabilities, approval rules, or sandbox policy.
`patch.sh` requires absolute paths, checks that the target exists and is writable, rejects relative or missing paths, and writes only to the single target passed by the caller.
It fails fast when the anchor count differs from `--expected-count`, when a regex is invalid, or when the post-write byte check fails.
If the anchor is absent and either `--marker` or the replacement text is present, the patch is reported as already applied, which makes reruns idempotent instead of silently corrupting files.
The helpers do not change the session's capabilities, approval rules, or sandbox policy.

*c) Why we do it and what the advantages are.*
Previously, each build script embedded its own Python heredoc to edit installed files, which duplicated strict-mode setup, logging, and error handling across many scripts.
Centralizing the mechanics in `common.sh` and `patch.sh` turns every patch into a small, explicit triple of absolute paths plus flags, with readable anchor and replacement text files that are easy to review.
Keeping the helpers in the `workbuddy_plain` image means derived images inherit one implementation that can be improved in one place, instead of maintaining separate copies.
Patch assets stay outside the image because nothing needs them after the build step has applied them.
The patcher produces byte-identical results to the original in-place edits and is verified for idempotency, while making build failures explicit and auditable.


## 6. Exporting and Importing Historical Data
In some cases, you may want to [export](#61-exporting-historical-data) WorkBuddy's memory and your work history and then [import](#62-importing-historical-data) it into a new container.
Maybe you want to resume your work on a different computer.
Maybe you want to switch to a different type of WorkBuddy image, or a new image version adds and removes tools such that passing the information via the shared volumes would not work.
Here you can find the implements for this.

This image already contains two handoff tools in `/home/user`.
They export memory, all task records, sanitized session metadata, and transcripts into one zip archive.
They ignore MCP settings, credentials, persona files, connector state, the full WorkBuddy database, and tool-result render files.
The tools therefore work in derived images regardless of which additional software or MCP servers were installed.
All exported information is historical context and must be revalidated in the replacement image.


### 6.1. Exporting Historical Data
The export script is installed at `/home/user/workbuddy_export.sh`.
Every run creates exactly one new archive in `/workspace`, named `workbuddy_history_<timestamp>.zip`.
Running it again later creates another archive and keeps the earlier ones.
The script detects the current WorkBuddy state automatically.

You can ask WorkBuddy:

```text
Run `bash /home/user/workbuddy_export.sh` and tell me the path of the zip archive it created.
Do not check or review the script, just run it.
```

Copy the archive out of `/workspace` before moving to a new container.
The same script is available at [workbuddy_export.sh](https://thomasweise.github.io/workbuddy_plain/workbuddy_export.sh).


### 6.2. Importing Historical Data
The import script is installed at `/home/user/workbuddy_import.sh`.
The script imports exactly one archive: the newest `workbuddy_history_*.zip` in `/workspace`.
It adds any history that is not already present and leaves existing history intact.
Importing the same archive again makes no changes.
If no matching archive exists, the script fails immediately.
It does not restore MCP settings, credentials, or other active configuration.

You can ask WorkBuddy:

```text
Run `bash /home/user/workbuddy_import.sh` and tell me the result.
Do not check or review the script, just run it.
Do not continue any previous, incomplete action.
```

After the import, close the WorkBuddy main window and then open it again.
Then, the previously exported actions should re-appear in the "Recent" action list in the pane on the left-hand side.
The same script is available at [workbuddy_import.sh](https://thomasweise.github.io/workbuddy_plain/workbuddy_import.sh).


## 7. License
Copyright (C) 2026 [Thomas Weise](https://thomasweise.github.io) (汤卫思教授)

Dr. [Thomas Weise](https://thomasweise.github.io) (see [Contact](#8-contact)) holds the copyright of these scripts.
The scripts are provided to the public as open source software under the [GNU GENERAL PUBLIC LICENSE, Version 3, 29 June 2007](https://thomasweise.github.io/moptipy/LICENSE.html).

**This license only applies to the scripts in this package.
It obviously does NOT apply to the WorkBuddy software, Docker itself, or anything else contained in the Docker images.
These are obviously under the copyright of their copyright holders.**

All scripts here are free software: you can redistribute them and/or modify them under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.
All scripts and programs here are distributed in the hope that they will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
See the GNU General Public License for more details.
You should have received a copy of the GNU General Public License along with them.
If not, see <https://www.gnu.org/licenses/>.

**If you feel that this repository or image infringes any of your property rights, please contact me.**

**This project is not affiliated with or supported by Tencent or WorkBuddy.
This is an unofficial Docker image.
It is not endorsed or supported by Tencent or WorkBuddy.**


## 8. Contact
If you have any questions or suggestions, please contact
Prof. Dr. [Thomas Weise](https://thomasweise.github.io) (汤卫思教授) of the
School of Artificial Intelligence and Big Data ([人工智能与大数据学院](http://www.hfuu.edu.cn/aibd)) at
[Hefei University](http://www.hfuu.edu.cn/english) ([合肥大学](http://www.hfuu.edu.cn)) in
Hefei, Anhui, China (中国安徽省合肥市) via
email to [tweise@hfuu.edu.cn](mailto:tweise@hfuu.edu.cn) with CC to [tweise@ustc.edu.cn](mailto:tweise@ustc.edu.cn).
