<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-11-30"
description: Install the VCF Consumption CLI, kubectl and VCF CLI plugins on macOS, Linux or Windows in VCF 9.1.1, from Broadcom Support downloads or from the Supervisor, by hand or with scripts.
keywords: VCF 9.1.1, VCF Consumption CLI, vcf, kubectl, VCF CLI plugins, PluginBundle, Supervisor, macOS ARM64, Linux AMD64, Windows AMD64
lang: en
-->

# Install the VCF CLI, kubectl and VCF CLI Plugins

This guide installs the **VCF Consumption CLI** (`vcf`), **kubectl** and the **VCF CLI plugins** on an administration workstation for VMware Cloud Foundation (VCF) 9.1.1. You download the files from **Broadcom Support** or from the **Supervisor**, then install them by hand or with a script.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. These tools are needed before you can create a Supervisor or VKS context and work with VKS clusters.

## Project Overview

**Deployment objective:** Install `vcf`, `kubectl` and the VCF CLI plugins on a macOS ARM64, Linux AMD64 or Windows AMD64 workstation. These are the client tools you use to log in to the Supervisor and to create and operate VKS clusters.

**Project scope:** Two download sources (Broadcom Support or the Supervisor) and two ways to install (by hand or with scripts), backed by download tables, step-by-step procedures, checksum and installation checks, and screenshots of both download pages.

| What | Where |
|------|-------|
| **Manual steps** – download, verify and install on macOS, Linux and Windows | This guide + [screen-captures](./screen-captures) |
| **Endpoint helpers** – find the Supervisor API endpoint from vCenter (Bash, PowerShell 7, PowerShell 5.1, CMD) | [`01-get-supervisor-endpoint.sh`](./01-get-supervisor-endpoint.sh) · [`02-…-ps7.ps1`](./02-get-supervisor-endpoint-ps7.ps1) · [`03-…-ps5.ps1`](./03-get-supervisor-endpoint-ps5.ps1) · [`04-….bat`](./04-get-supervisor-endpoint.bat) |
| **Installers, option 1** – install files already downloaded from Broadcom Support | [`install-from-broadcom-support/`](./install-from-broadcom-support/) |
| **Installers, option 2** – download the CLI and kubectl from the Supervisor and install them | [`install-from-supervisor-download-page/`](./install-from-supervisor-download-page/) |

This guide covers both download options, the manual install for each platform, the scripts, verification and troubleshooting. To log in after installing, continue with the [Supervisor and VKS context guide](../42-create-vks-context/Readme.md).

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Prerequisites](#2-prerequisites)
3. [Choose a Download Option](#3-choose-a-download-option)
4. [Download the Files](#4-download-the-files)
5. [Verify the Downloads](#5-verify-the-downloads)
6. [Install on macOS or Linux](#6-install-on-macos-or-linux)
7. [Install on Windows](#7-install-on-windows)
8. [Install with Scripts](#8-install-with-scripts)
9. [Verify the Installation](#9-verify-the-installation)
10. [Clean Up](#10-clean-up)
11. [Troubleshooting](#11-troubleshooting)
12. [Project Files](#12-project-files)
13. [References](#13-references)

---

## 1. Reference Environment

The file names and paths in this guide come from the scripts in this project.

| Component | Version or build |
|-----------|------------------|
| VMware Cloud Foundation | 9.1.1.0-545627-2026-09 |
| VCF CLI (Broadcom Support) | 9.1.1.0100.25746586 |
| VCF CLI plugins – macOS and Linux | 9.1.1.0100.25793136 |
| VCF CLI plugins – Windows | 9.1.1.0300.25882127 |
| VCF CLI (Supervisor) | v9.1.1.0 / build 25662425 |
| kubectl (Kubernetes download) | v1.33.6 |
| kubectl (Supervisor) | Bundled in `vsphere-plugin.zip`; check with `kubectl version --client` |

What gets installed:

| Component | Command | Purpose |
|-----------|---------|---------|
| VCF Consumption CLI | `vcf` | Create contexts and use VCF services. |
| Kubernetes client | `kubectl` | Manage Kubernetes resources. |
| VCF CLI plugins | listed by `vcf plugin list` | Add service commands, such as cluster and namespace operations. |
| vSphere login plugin (optional, deprecated) | `kubectl vsphere` | Legacy login only. Ships in `vsphere-plugin.zip`, not in the PluginBundle. |

> **Note:** kubectl must be within one minor version of the API server. `v1.33.6` works with API servers `1.32` to `1.34`. For `1.35` or later, use a newer client. See the [version-skew policy](https://kubernetes.io/releases/version-skew-policy/).

---

## 2. Prerequisites

| Requirement | Details |
|-------------|---------|
| Workstation | macOS ARM64 (Apple Silicon), Linux AMD64, or Windows 10/11 AMD64. |
| Broadcom account | Access to the VCF 9.1.1.0 CLI and plugin downloads. Both options need the PluginBundle from Broadcom Support. |
| Network | Internet for option 1. HTTPS to the Supervisor for option 2. For an offline workstation, download and verify elsewhere, then copy the files to Downloads. |
| macOS / Linux tools | Bash, `tar`, `install`, `sudo`, `unzip` (Supervisor tools), `curl` (Supervisor installers), `jq` (helper 01), `shasum` or `sha256sum`. |
| Windows tools | PowerShell 5.1 or 7. The CMD installers need `tar.exe`; the Supervisor CMD installer also needs `curl.exe` and bsdtar or 7-Zip, and can install them with WinGet. |
| Permissions | `sudo` for `/usr/local/bin` on macOS/Linux. Write access to your user profile and user PATH on Windows. |
| Endpoint helpers | vCenter address, credentials and read access to the cluster and Supervisor. |
| macOS + Supervisor kubectl | Rosetta 2, because the Supervisor kubectl for macOS is AMD64. Or use the native ARM64 kubectl from option 1. |

---

## 3. Choose a Download Option

Pick **one** option for the CLI and kubectl. The PluginBundle always comes from Broadcom Support.

| | Option 1 – Broadcom Support | Option 2 – Supervisor |
|---|---|---|
| VCF CLI | Broadcom Support | Supervisor download page |
| kubectl | Kubernetes (`dl.k8s.io`), native for each platform | Supervisor `vsphere-plugin.zip` (AMD64 only on macOS) |
| VCF CLI plugins | Broadcom Support PluginBundle | Broadcom Support PluginBundle |
| Best for | Preparing all files in advance, offline installs | Matching the CLI to a running Supervisor |

---

## 4. Download the Files

Save every file and its checksum in `~/Downloads` (macOS/Linux) or `%USERPROFILE%\Downloads` (Windows). Keep the CLI archive and the PluginBundle as separate files.

All Broadcom files are in the [Broadcom Support download group for VCF 9.1.1.0](<https://support.broadcom.com/group/ecx/productfiles?displayGroup=VMware%20Cloud%20Foundation%209&release=9.1.1.0&os=&servicePk=545627&language=EN&groupId=545621>). To browse there by hand: **My Downloads → VMware Cloud Foundation → VMware Cloud Foundation 9 → 9.1.1.0**.

### 4.1. Option 1 – Broadcom Support

1. Open **VCF Consumption CLI → View Group** and download the CLI archive for your platform.
2. Open **VCF Consumption CLI Plugins → View Group** and download the **PluginBundle** for your platform.
3. Download kubectl from the link in the table below.
4. **Check:** three files are in Downloads, with the exact names below.

| Platform | VCF CLI archive | PluginBundle | kubectl |
|----------|-----------------|--------------|---------|
| macOS ARM64 | `VCF-Consumption-CLI-Darwin_ARM64-9.1.1.0100.25746586.tar.gz` | `VCF-Consumption-CLI-PluginBundle-Darwin_ARM64-9.1.1.0100.25793136.tar.gz` | [`kubectl`](https://dl.k8s.io/release/v1.33.6/bin/darwin/arm64/kubectl) |
| Linux AMD64 | `VCF-Consumption-CLI-Linux_AMD64-9.1.1.0100.25746586.tar.gz` | `VCF-Consumption-CLI-PluginBundle-Linux_AMD64-9.1.1.0100.25793136.tar.gz` | [`kubectl`](https://dl.k8s.io/release/v1.33.6/bin/linux/amd64/kubectl) |
| Windows AMD64 | `VCF-Consumption-CLI-Windows_AMD64-9.1.1.0100.25746586.zip` | `VCF-Consumption-CLI-PluginBundle-Windows_AMD64-9.1.1.0300.25882127.zip` | [`kubectl.exe`](https://dl.k8s.io/release/v1.33.6/bin/windows/amd64/kubectl.exe) |

> **Note:** Pick the binary **PluginBundle**, not the **OCI-PluginBundle** (that one is for registries). The Windows PluginBundle has a different build from the CLI.

Broadcom Support, captured 2026-11-18 – open **View Group** on both marked rows:

[![Broadcom Support with the VCF Consumption CLI and VCF Consumption CLI Plugins download groups](./screen-captures/vcf-consumption-broadcom-support.jpg)](./screen-captures/vcf-consumption-broadcom-support.jpg)

### 4.2. Option 2 – Supervisor

1. Find the Supervisor endpoint. In the vSphere Client, go to **Supervisor Management → Namespaces → \<namespace\> → Summary → Status → Link to CLI Tools → Open**. Or run an [endpoint helper](#81-endpoint-helpers).
2. On the **VCF Consumption Command Line Interface** page, select **OS** and **Arch**, then download **VCF CLI** and its checksum, `sha256sum.txt`.
3. Expand **kubectl-vsphere plugin** and download `vsphere-plugin.zip`. It holds kubectl and the deprecated login plugin.
4. Download the **PluginBundle** for your platform from Broadcom Support (same file as in [option 1](#41-option-1--broadcom-support)).
5. **Check:** `vcf-cli.tar.gz` (or `vcf-cli.zip`), `sha256sum.txt`, `vsphere-plugin.zip` and the PluginBundle are in Downloads.

Direct paths, relative to `https://<SUPERVISOR_API_ENDPOINT>/wcp/`:

| Platform | VCF CLI | kubectl tools package |
|----------|---------|-----------------------|
| macOS | `vcf-cli/v9.1.1.0/25662425/darwin/arm64/vcf-cli.tar.gz` | `plugin/darwin-amd64/vsphere-plugin.zip` |
| Linux | `vcf-cli/v9.1.1.0/25662425/linux/amd64/vcf-cli.tar.gz` | `plugin/linux-amd64/vsphere-plugin.zip` |
| Windows | `vcf-cli/v9.1.1.0/25662425/windows/amd64/vcf-cli.zip` | `plugin/windows-amd64/vsphere-plugin.zip` |

The build number `25662425` changes with the Supervisor. If a path returns 404, copy the current link from the Supervisor page.

Supervisor download page, captured 2026-11-18 at the lab endpoint `10.55.16.4`. The top button gives the VCF CLI; the lower **kubectl-vsphere plugin** section gives `vsphere-plugin.zip`. Neither gives the PluginBundle.

[![Supervisor download page with the VCF CLI download and the separate kubectl-vsphere plugin package](./screen-captures/vcf-consumption-supervisor-download.jpg)](./screen-captures/vcf-consumption-supervisor-download.jpg)

---

## 5. Verify the Downloads

Check every file before you install it. Stop if a hash does not match. The installer scripts do not check hashes.

| File | macOS | Linux | Windows PowerShell |
|------|-------|-------|--------------------|
| Supervisor CLI (`sha256sum.txt`) | `shasum -a 256 --check sha256sum.txt` | `sha256sum --check sha256sum.txt` | `Get-FileHash .\vcf-cli.zip` and compare with `Get-Content .\sha256sum.txt` |
| Broadcom CLI or PluginBundle | `shasum -a 256 <file>` | `sha256sum <file>` | `Get-FileHash -Algorithm SHA256 <file>` |
| kubectl (option 1) | `echo "$(cat kubectl.sha256)  kubectl" \| shasum -a 256 --check` | `echo "$(cat kubectl.sha256)  kubectl" \| sha256sum --check` | `(Get-FileHash .\kubectl.exe).Hash -eq (Get-Content .\kubectl.exe.sha256).Trim()` |

- Run the commands from Downloads.
- For Broadcom files, compare the hash with the value shown on the portal for that exact file.
- For kubectl, get the checksum by adding `.sha256` to the download URL, e.g. [macOS](https://dl.k8s.io/release/v1.33.6/bin/darwin/arm64/kubectl.sha256) · [Linux](https://dl.k8s.io/release/v1.33.6/bin/linux/amd64/kubectl.sha256) · [Windows](https://dl.k8s.io/release/v1.33.6/bin/windows/amd64/kubectl.exe.sha256).
- **Check:** `OK` on macOS/Linux, `True` or a matching hash on Windows.

---

## 6. Install on macOS or Linux

Use one Bash session for all steps. These steps keep your existing VCF settings and contexts.

### 6.1. Set the Variables

Run the block for your platform:

```bash
# macOS ARM64
WORK_DIR=${HOME}/Downloads/vcf-cli-manual
CLI_ARCHIVE=VCF-Consumption-CLI-Darwin_ARM64-9.1.1.0100.25746586.tar.gz   # option 2: vcf-cli.tar.gz
CLI_BINARY=vcf-cli-darwin_arm64
PLUGIN_ARCHIVE=VCF-Consumption-CLI-PluginBundle-Darwin_ARM64-9.1.1.0100.25793136.tar.gz
```

```bash
# Linux AMD64
WORK_DIR=${HOME}/Downloads/vcf-cli-manual
CLI_ARCHIVE=VCF-Consumption-CLI-Linux_AMD64-9.1.1.0100.25746586.tar.gz    # option 2: vcf-cli.tar.gz
CLI_BINARY=vcf-cli-linux_amd64
PLUGIN_ARCHIVE=VCF-Consumption-CLI-PluginBundle-Linux_AMD64-9.1.1.0100.25793136.tar.gz
```

### 6.2. Install the VCF CLI

```bash
# Extract the CLI archive.
mkdir -p ${WORK_DIR}/cli
tar -xzf ${HOME}/Downloads/${CLI_ARCHIVE} -C ${WORK_DIR}/cli

# Install it as /usr/local/bin/vcf.
sudo mkdir -p /usr/local/bin
sudo install -m 755 ${WORK_DIR}/cli/${CLI_BINARY} /usr/local/bin/vcf

# Show the version.
/usr/local/bin/vcf version
```

### 6.3. Install kubectl

Option 1 – native kubectl:

```bash
# Install the downloaded kubectl.
sudo install -m 755 ${HOME}/Downloads/kubectl /usr/local/bin/kubectl
```

On macOS, if the system blocks the file, remove the quarantine flag and try again: `xattr -d com.apple.quarantine ${HOME}/Downloads/kubectl`.

Option 2 – Supervisor kubectl (AMD64 on macOS, needs Rosetta 2):

```bash
# Extract the Supervisor tools package.
unzip ${HOME}/Downloads/vsphere-plugin.zip -d ${WORK_DIR}/vsphere-plugin

# Install kubectl from it.
sudo install -m 755 ${WORK_DIR}/vsphere-plugin/bin/kubectl /usr/local/bin/kubectl

# Optional: install the deprecated kubectl vsphere login plugin.
sudo install -m 755 ${WORK_DIR}/vsphere-plugin/bin/kubectl-vsphere /usr/local/bin/kubectl-vsphere
```

**Check:** `/usr/local/bin/kubectl version --client` shows the expected version.

### 6.4. Install the VCF CLI Plugins

```bash
# Extract the PluginBundle.
mkdir -p ${WORK_DIR}/vcf-plugins
tar -xzf ${HOME}/Downloads/${PLUGIN_ARCHIVE} -C ${WORK_DIR}/vcf-plugins

# Install all plugins from the extracted folder.
/usr/local/bin/vcf plugin install all --local-source ${WORK_DIR}/vcf-plugins

# List the installed plugins.
/usr/local/bin/vcf plugin list
```

If the archive has a wrapper folder, point `--local-source` at the folder that holds the bundle. See [Installing the VCF CLI in Internet Restricted Environments](<https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/consumer-interfaces-in-vcf/installing-and-using-vcf-cli-v9/installing-the-vcf-cli-in-internet-connected-environments/installing-the-vcf-cli-in-internet-restricted-environments(2).html>).

### 6.5. Set PATH

Make sure `/usr/local/bin` is in PATH. If not, add `export PATH=/usr/local/bin:${PATH}` to `~/.zshrc` (macOS) or `~/.bashrc` (Bash). Open a new terminal and go to [Verify the Installation](#9-verify-the-installation).

---

## 7. Install on Windows

Use one PowerShell 5.1 or 7 session for all steps. No administrator rights are needed.

### 7.1. Set the Variables

```powershell
$DownloadDir   = "$HOME\Downloads"
$WorkDir       = "$DownloadDir\vcf-cli-manual"
$InstallDir    = "$([Environment]::GetFolderPath('LocalApplicationData'))\Programs\vcf"
$CliArchive    = "$DownloadDir\VCF-Consumption-CLI-Windows_AMD64-9.1.1.0100.25746586.zip"   # option 2: "$DownloadDir\vcf-cli.zip"
$PluginArchive = "$DownloadDir\VCF-Consumption-CLI-PluginBundle-Windows_AMD64-9.1.1.0300.25882127.zip"
```

### 7.2. Install the VCF CLI

```powershell
# Create the work and install folders.
New-Item -ItemType Directory -Path "$WorkDir\cli", $InstallDir -Force | Out-Null

# Extract the CLI and install it as vcf.exe.
Expand-Archive -LiteralPath $CliArchive -DestinationPath "$WorkDir\cli"
Copy-Item "$WorkDir\cli\vcf-cli-windows_amd64.exe" "$InstallDir\vcf.exe" -Force

# Show the version.
& "$InstallDir\vcf.exe" version
```

### 7.3. Install kubectl

Option 1 – native kubectl:

```powershell
# Install the downloaded kubectl.exe.
Copy-Item "$DownloadDir\kubectl.exe" "$InstallDir\kubectl.exe" -Force
```

Option 2 – Supervisor kubectl:

```powershell
# Extract the Supervisor tools package and install kubectl.exe.
Expand-Archive -LiteralPath "$DownloadDir\vsphere-plugin.zip" -DestinationPath "$WorkDir\vsphere-plugin"
Copy-Item "$WorkDir\vsphere-plugin\bin\kubectl.exe" "$InstallDir\kubectl.exe" -Force

# Optional: install the deprecated kubectl vsphere login plugin.
Copy-Item "$WorkDir\vsphere-plugin\bin\kubectl-vsphere.exe" "$InstallDir\kubectl-vsphere.exe" -Force
```

**Check:** `& "$InstallDir\kubectl.exe" version --client` shows the expected version.

### 7.4. Install the VCF CLI Plugins

```powershell
# Extract the PluginBundle.
Expand-Archive -LiteralPath $PluginArchive -DestinationPath "$WorkDir\vcf-plugins"

# Install all plugins from the extracted folder.
& "$InstallDir\vcf.exe" plugin install all --local-source "$WorkDir\vcf-plugins"

# List the installed plugins.
& "$InstallDir\vcf.exe" plugin list
```

### 7.5. Set the User PATH

1. Open **Edit environment variables for your account**.
2. Under **User variables**, select **Path → Edit → New**.
3. Enter the install folder, normally `C:\Users\<user>\AppData\Local\Programs\vcf`.
4. Save, open a new terminal and go to [Verify the Installation](#9-verify-the-installation).

To use the PowerShell 7 scripts, install PowerShell 7 first: `winget install --id Microsoft.PowerShell --source winget`.

---

## 8. Install with Scripts

Run the scripts from this folder. Edit the values at the top of each script before you run it; the values in the repository are from the lab.

> **Note:** Every installer **deletes your local VCF settings, saved contexts, plugins and caches** before it installs. Save anything you need first. The manual steps in Chapters 6 and 7 do not do this.

### 8.1. Endpoint Helpers

Optional, for option 2. Set `VCENTER`, `VC_USER`, `VC_PASS` and `CLUSTER_NAME`, then run the helper for your shell.

| Script | Shell | Run |
|--------|-------|-----|
| [`01-get-supervisor-endpoint.sh`](./01-get-supervisor-endpoint.sh) | Bash (macOS/Linux) | `bash ./01-get-supervisor-endpoint.sh` |
| [`02-get-supervisor-endpoint-ps7.ps1`](./02-get-supervisor-endpoint-ps7.ps1) | PowerShell 7 | `pwsh -File .\02-get-supervisor-endpoint-ps7.ps1` |
| [`03-get-supervisor-endpoint-ps5.ps1`](./03-get-supervisor-endpoint-ps5.ps1) | PowerShell 5.1 | `powershell.exe -File .\03-get-supervisor-endpoint-ps5.ps1` |
| [`04-get-supervisor-endpoint.bat`](./04-get-supervisor-endpoint.bat) | CMD | `.\04-get-supervisor-endpoint.bat` |

- Helper 01 saves `SUPERVISOR_API_ENDPOINT` to `~/.zshrc` (macOS) or `~/.bash_profile` and `~/.profile` (Linux). Helpers 02–04 save it as a Windows user variable.
- Helpers 01–03 use the first matching cluster and Supervisor. Helper 04 needs exactly one match. Confirm the endpoint belongs to the right Supervisor.
- The installers do **not** read the saved variable. Copy the endpoint into the installer's `SUPERVISOR_API_ENDPOINT` line.

### 8.2. Option 1 – Install from Broadcom Support Files

Put the three files from [section 4.1](#41-option-1--broadcom-support) in Downloads first. These scripts do not download anything.

| Script | Platform | Run |
|--------|----------|-----|
| [`10-install-vcf-cli-macos-arm64.sh`](./install-from-broadcom-support/10-install-vcf-cli-macos-arm64.sh) | macOS ARM64 | `bash ./install-from-broadcom-support/10-install-vcf-cli-macos-arm64.sh` |
| [`11-install-vcf-linux-amd64.sh`](./install-from-broadcom-support/11-install-vcf-linux-amd64.sh) | Linux AMD64 | `bash ./install-from-broadcom-support/11-install-vcf-linux-amd64.sh` |
| [`12-install-vcf-cli-windows-amd64.bat`](./install-from-broadcom-support/12-install-vcf-cli-windows-amd64.bat) | Windows CMD | `.\install-from-broadcom-support\12-install-vcf-cli-windows-amd64.bat` |

Settings: `DOWNLOAD_DIR`, `VCF_CLI_DOWNLOAD_FILE`, `KUBECTL_DOWNLOAD_FILE`, `VCF_CLI_PLUGIN_DOWNLOAD_FILE`, `WORK_DIR`.

### 8.3. Option 2 – Install from the Supervisor

Put the PluginBundle at the script's `VCF_CLI_PLUGIN_DOWNLOAD_FILE` path first: `/tmp` for the Bash scripts, `%USERPROFILE%\Downloads` for Windows. The script downloads the CLI and kubectl from the Supervisor.

| Script | Platform | Run |
|--------|----------|-----|
| [`10-install-vcf-cli-macos-arm64.sh`](./install-from-supervisor-download-page/10-install-vcf-cli-macos-arm64.sh) | macOS ARM64 | `bash ./install-from-supervisor-download-page/10-install-vcf-cli-macos-arm64.sh` |
| [`11-install-vcf-cli-linux-amd64.sh`](./install-from-supervisor-download-page/11-install-vcf-cli-linux-amd64.sh) | Linux AMD64 | `bash ./install-from-supervisor-download-page/11-install-vcf-cli-linux-amd64.sh` |
| [`12-install-vcf-cli-windows-amd64.bat`](./install-from-supervisor-download-page/12-install-vcf-cli-windows-amd64.bat) | Windows CMD | `.\install-from-supervisor-download-page\12-install-vcf-cli-windows-amd64.bat` |
| [`13-install-vcf-cli-windows-amd64-ps7.ps1`](./install-from-supervisor-download-page/13-install-vcf-cli-windows-amd64-ps7.ps1) | PowerShell 7 | `pwsh -File .\install-from-supervisor-download-page\13-install-vcf-cli-windows-amd64-ps7.ps1` |
| [`14-install-vcf-cli-windows-amd64-ps5.ps1`](./install-from-supervisor-download-page/14-install-vcf-cli-windows-amd64-ps5.ps1) | PowerShell 5.1 | `powershell.exe -File .\install-from-supervisor-download-page\14-install-vcf-cli-windows-amd64-ps5.ps1` |

Settings: `SUPERVISOR_API_ENDPOINT` (no `https://`), `VCF_CLI_DOWNLOAD_URL`, `KUBECTL_DOWNLOAD_URL`, `VCF_CLI_PLUGIN_DOWNLOAD_FILE`, `WORK_DIR`.

### 8.4. What the Installers Do

| Step | Option 1 installers | Option 2 installers |
|------|---------------------|---------------------|
| Inputs | CLI, kubectl and PluginBundle from Downloads | PluginBundle from the local path; CLI and `vsphere-plugin.zip` from the Supervisor |
| Reset | Delete the VCF folders below | Same |
| Install | `vcf` and `kubectl` (native) | `vcf` and `kubectl` (macOS kubectl is AMD64); `kubectl-vsphere` is not installed |
| Plugins | `vcf plugin install all --local-source`, then `vcf plugin list` | Same |
| PATH | Windows CMD sets PATH for the current window only; set the user PATH yourself | Windows scripts set the user PATH; PowerShell scripts also add the alias `k` for kubectl |
| Clean up | Remove the work folder; keep the original downloads | Same |

Folders the installers delete, under your home folder:

| Folder | Contents |
|--------|----------|
| `.cache/vcf` | Caches, including the plugin inventory |
| `.config/vcf` | Configuration and saved contexts |
| `.config/vcf-cli-telemetry` | Telemetry settings |
| `.local/share/vcf-cli` | CLI data |
| `.local/vcf` | Local data and plugins |
| `.local/vcf-cli-telemetry` | Telemetry data |

`~/.kube/config` is not deleted, but you may need to log in again. A finished message is not proof of success: run the checks in Chapter 9.

---

## 9. Verify the Installation

Open a new terminal and run:

```bash
# Show which vcf and kubectl run (Windows PowerShell: Get-Command vcf, kubectl; CMD: where vcf).
command -v vcf kubectl

# Show the versions.
vcf version
kubectl version --client

# List the installed plugins.
vcf plugin list
```

| Check | Expected result |
|-------|-----------------|
| Location | `/usr/local/bin` (macOS/Linux) or `%LOCALAPPDATA%\Programs\vcf` (Windows) |
| `vcf version` | Matches the CLI package and your platform |
| `kubectl version --client` | `v1.33.6` for option 1; the bundled version for option 2 |
| `vcf plugin list` | The plugins are listed. Plugin versions can differ from the CLI version. |
| `kubectl vsphere --help` | Works only if you installed the optional login plugin |

These checks prove the tools run, not that you can reach a cluster. Next, follow the [Supervisor and VKS context guide](../42-create-vks-context/Readme.md).

---

## 10. Clean Up

After a successful check, delete the manual work folder. This does not uninstall anything.

```bash
# macOS / Linux
rm -rf ${HOME}/Downloads/vcf-cli-manual
```

```powershell
# Windows PowerShell
Remove-Item -LiteralPath "$HOME\Downloads\vcf-cli-manual" -Recurse -Force
```

If plugins stop syncing after a Supervisor update, follow [Broadcom KB 456268](<https://knowledge.broadcom.com/external/article/456268>). Its discovery-disable step is for that issue only; it is commented out in the installers.

---

## 11. Troubleshooting

| Symptom | Check or action |
|---------|-----------------|
| File not found | Compare the exact file name and folder with the tables in Chapter 4. Browsers may add `(1)` to the name. |
| Installer uses an old endpoint | Edit `SUPERVISOR_API_ENDPOINT` in the installer. The saved variable is not used. |
| Helper shows the wrong Supervisor | Helpers 01–03 use the first match. Check the cluster and endpoint in the vSphere Client. |
| Helper 04 saves nothing | It needs exactly one matching cluster and one Supervisor. |
| Supervisor download returns 404 | The build in the path changed. Copy the current link from the Supervisor page. |
| Certificate error | Trust the endpoint's CA. The lab scripts skip certificate checks; browsers do not. |
| Checksum does not match | Download the file and checksum again, for the same build and platform. |
| Expected executable not found after extract | Look for a wrapper folder. The scripts expect `vcf-cli-<os>_<arch>` at the top level. |
| `vcf` or `kubectl` not found | Check PATH and open a new terminal. The option 1 CMD installer does not set the user PATH. |
| An older version runs | Run `command -v`, `Get-Command` or `where`; another copy is earlier in PATH. |
| "Bad CPU type" on macOS | The Supervisor kubectl is AMD64. Install Rosetta 2 or use the native kubectl from option 1. |
| macOS blocks kubectl | Verify the checksum, then remove the quarantine flag ([section 6.3](#63-install-kubectl)). |
| `-SkipCertificateCheck` not recognized | That needs PowerShell 7. Use scripts 03 or 14 on PowerShell 5.1. |
| Windows ZIP extract fails | The CMD installers need Windows `tar.exe`; the Supervisor CMD installer needs bsdtar or 7-Zip. GNU tar cannot extract ZIP files. |
| Plugin install fails | Use the binary PluginBundle for your platform, extracted, as `--local-source`. Not the CLI archive, the OCI bundle or a compressed file. |
| Discovery error offline | It can appear even when the local install worked. Check `vcf plugin list`. |
| `kubectl vsphere` missing | The installers copy only kubectl. Install the login plugin by hand if you need it. |
| Tools work, cluster access fails | Set up the context and check login, permissions and network with the [context guide](../42-create-vks-context/Readme.md). |

---

## 12. Project Files

```text
41-install-vcf-cli-kubectl/
├── Readme.md
├── 01-get-supervisor-endpoint.sh
├── 02-get-supervisor-endpoint-ps7.ps1
├── 03-get-supervisor-endpoint-ps5.ps1
├── 04-get-supervisor-endpoint.bat
├── install-from-broadcom-support/
│   ├── 10-install-vcf-cli-macos-arm64.sh
│   ├── 11-install-vcf-linux-amd64.sh
│   └── 12-install-vcf-cli-windows-amd64.bat
├── install-from-supervisor-download-page/
│   ├── 10-install-vcf-cli-macos-arm64.sh
│   ├── 11-install-vcf-cli-linux-amd64.sh
│   ├── 12-install-vcf-cli-windows-amd64.bat
│   ├── 13-install-vcf-cli-windows-amd64-ps7.ps1
│   └── 14-install-vcf-cli-windows-amd64-ps5.ps1
└── screen-captures/
    ├── vcf-consumption-broadcom-support.jpg
    └── vcf-consumption-supervisor-download.jpg
```

Files created or changed on the workstation:

| File or folder | Created by | Notes |
|----------------|------------|-------|
| `~/Downloads/vcf-cli-manual/` | Manual steps | Safe to delete after verification |
| `~/vcf-cli-install/` or `%USERPROFILE%\vcf-cli-install\` | Installers | Work folder; cleared at start and removed at the end |
| `/usr/local/bin/vcf`, `/usr/local/bin/kubectl` | macOS/Linux install | Installed tools |
| `%LOCALAPPDATA%\Programs\vcf\` | Windows install | Installed tools |
| `~/.zshrc`, `~/.bash_profile`, `~/.profile` | Helper 01 | `SUPERVISOR_API_ENDPOINT` export |
| Windows user environment | Helpers 02–04, option 2 Windows installers | `SUPERVISOR_API_ENDPOINT` and user PATH |
| PowerShell `$PROFILE` | Installers 13 and 14 | Adds `Set-Alias -Name k -Value kubectl` once |

---

## 13. References

- [Broadcom Support – VCF 9.1.1.0 download group](<https://support.broadcom.com/group/ecx/productfiles?displayGroup=VMware%20Cloud%20Foundation%209&release=9.1.1.0&os=&servicePk=545627&language=EN&groupId=545621>)
- [Download and Install the VCF Consumption CLI](<https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/managing-vsphere-kuberenetes-service-clusters-and-workloads/configuring-identity-and-access-for-tkg-service-clusters/connecting-to-vsphere-with-tanzu-clusters/download-and-install-the-kubernetes-cli-tools-for-vsphere.html>)
- [Installing the VCF CLI](<https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/consumer-interfaces-in-vcf/installing-and-using-vcf-cli-v9/installing-the-vcf-cli-in-internet-connected-environments/install-the-vcf-cli(3).html>)
- [Installing the VCF CLI in Internet Restricted Environments](<https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/consumer-interfaces-in-vcf/installing-and-using-vcf-cli-v9/installing-the-vcf-cli-in-internet-connected-environments/installing-the-vcf-cli-in-internet-restricted-environments(2).html>)
- [Broadcom KB 456268 – VCF CLI plugins not installed after a Supervisor update](<https://knowledge.broadcom.com/external/article/456268>)
- [Install kubectl on macOS](<https://kubernetes.io/docs/tasks/tools/install-kubectl-macos/>)
- [Install kubectl on Linux](<https://kubernetes.io/docs/tasks/tools/install-kubectl-linux/>)
- [Install kubectl on Windows](<https://kubernetes.io/docs/tasks/tools/install-kubectl-windows/>)
- [Kubernetes version-skew policy](<https://kubernetes.io/releases/version-skew-policy/>)
- [Install PowerShell 7 on Windows](<https://learn.microsoft.com/en-us/powershell/scripting/install/install-powershell-on-windows>)
