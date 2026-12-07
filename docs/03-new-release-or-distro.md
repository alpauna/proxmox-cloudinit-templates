# 3. Next Debian release or another distro, top to bottom

Everything distro-specific lives in one profile file. A new release is usually
**copy a profile, change five lines, build, verify**.

## Steps

1. **Find the official cloud image.** Look for "generic cloud", "GenericCloud", or
   "cloudimg" in qcow2 format with cloud-init preinstalled:

   | Distro | Image index | Checksum file | Format | Default user |
   |---|---|---|---|---|
   | Debian 14 "forky" | `cloud.debian.org/images/cloud/forky/latest/` | `SHA512SUMS` | GNU | debian |
   | Debian 13 "trixie" | `cloud.debian.org/images/cloud/trixie/latest/` | `SHA512SUMS` | GNU | debian |
   | Ubuntu 24.04 | `cloud-images.ubuntu.com/noble/current/` | `SHA256SUMS` | GNU | ubuntu |
   | Rocky 9 | `dl.rockylinux.org/pub/rocky/9/images/x86_64/` | `<file>.CHECKSUM` | BSD | rocky |
   | AlmaLinux 9 | `repo.almalinux.org/almalinux/9/cloud/x86_64/images/` | `CHECKSUM` | BSD | almalinux |
   | Fedora | `download.fedoraproject.org/pub/fedora/linux/releases/<N>/Cloud/x86_64/images/` | `*-CHECKSUM` | BSD | fedora |
   | openSUSE Leap | `download.opensuse.org/distribution/leap/<v>/appliances/` (`*-NoCloud.qcow2`) | `.sha256` | GNU | opensuse |

   Use the "genericcloud" or "NoCloud" flavours, not cloud-vendor ones (azure/ec2/gce).
   They lack the drivers and agents Proxmox doesn't need.

2. **Copy the closest profile.**
   ```bash
   cp ansible/profiles/debian13.yml ansible/profiles/debian14.yml
   ```
   Edit: `profile_name`, `image_url`, `image_sums_url`, `image_sums_algo`,
   `image_basename` (exact filename as listed in the checksum file),
   `template_vmid` (free; scheme 9xy0 = distro/version), `template_name`,
   `template_tags`, `default_user`, `guest_packages`, `os_family_expected`
   (`Debian` or `RedHat`).

3. **Check package names** for the family:

   | Purpose | Debian/Ubuntu | RHEL/Rocky/Alma/Fedora | openSUSE |
   |---|---|---|---|
   | guest agent | qemu-guest-agent | qemu-guest-agent | qemu-guest-agent |
   | root grow | cloud-guest-utils | cloud-utils-growpart | growpart |
   | DNS tools | bind9-dnsutils | bind-utils | bind-utils |
   | locale | locales | glibc-langpack-en | glibc-locale |
   | auto updates | unattended-upgrades | dnf-automatic | (zypper, timer) |
   | vim | vim | vim-enhanced | vim |

4. **Check family-specific tasks.** `ansible/tasks/guest_configure.yml` already
   handles Debian (`apt`) and RedHat (`dnf`). For another family (SUSE, Arch),
   add `when: ansible_os_family == '…'` blocks for: upgrade, auto-updates, locale.
   `files/template-seal.sh` already cleans apt, dnf, and zypper caches and both
   netplan and NetworkManager cloud-init network files.

5. **Check the CPU model.** RHEL 9 clones (Rocky, Alma) need at least
   `x86-64-v2-AES` (`vm_cpu` in the profile overrides the site default).

6. **Build.**
   ```bash
   scripts/build-template.sh debian14
   ```
   On failure: read the error, `scripts/abort-build.sh <vmid>`, fix, re-run.
   [06](06-failures-and-workarounds.md) lists every failure already hit.

7. **Verify.** This step is not optional:
   ```bash
   scripts/verify-template.sh debian14
   ```
   It must print `PASS: unique machine-id, host key and IP…`.

8. **Smoke-test a real clone** with your normal workload, then retire the old
   template (UI → Remove; delete only once nothing is linked-cloned from it:
   Proxmox refuses while linked clones exist).

## Rebuilding the same release (monthly refresh)

Upstream rebuilds `latest/` regularly. The stored image is named after its checksum
(`debian13-<sha12>.qcow2`), so a refresh downloads only when upstream changed:

```bash
scripts/build-template.sh debian13 -e template_vmid=9132 -e template_name=debian13-cloud-v3
scripts/verify-template.sh debian13 -e template_vmid=9132
```

Old images on `cephfs:import/` can be removed in the UI (Storage → cephfs → Import).

## Doing it without Ansible

[04-manual-shell-runbook.md](04-manual-shell-runbook.md) is the same process as plain `qm`
commands, for a node where only a shell is available.
