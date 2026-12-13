# Windows PE Hardening, Code Signing & False-Positive Handling

## 1. Built-in Windows PE Hygiene (Active on Every Build)

Every Windows release binary (`dn-windows-x86_64.exe` and `dn-windows-i386.exe`) is built with:
- **`VERSIONINFO` (`src/pascal/dn_win.rc`):** Standard product metadata (`ProductName`, `FileDescription`, `FileVersion`, `OriginalFilename`, `LegalCopyright`, repository URL).
- **Application Manifest (`src/pascal/dn.manifest`):** Standard `asInvoker` execution level, Windows 7–11 compatibility GUIDs, and `longPathAware`.
- **PE Security Flags (`src/pascal/DN.PAS`):**
  - Win64: `{$SETPEOPTFLAGS $0160}` (`HIGH_ENTROPY_VA | DYNAMICBASE | NXCOMPAT`)
  - Win32: `{$SETPEOPTFLAGS $0140}` (`DYNAMICBASE | NXCOMPAT`)
- **SLSA Build Provenance:** Every release binary is attested via `actions/attest-build-provenance@v2` and verifiable via:
  ```bash
  gh attestation verify dn-windows-x86_64.exe --repo DOS-Navigator/DNR
  ```

## 2. Permanent Authenticode Code Signing via SignPath Foundation (Free for FLOSS)

Unsigned Windows `.exe` downloads from GitHub can still trigger Microsoft Defender SmartScreen / `Wacatac.!ml` cloud-ML heuristics until signed with an Authenticode certificate.

[SignPath Foundation](https://signpath.org/) provides free Authenticode code signing for open-source projects, and `.github/workflows/build-and-release.yml` is already wired to invoke it automatically once configured.

### Required SignPath Policy Statement (for Foundation Application)
> Free code signing provided by [SignPath.io](https://signpath.io/), certificate by [SignPath Foundation](https://signpath.org/).
>
> This project does not transfer any data to external networks without user action; all release artifacts are built reproducibly on GitHub Actions from public source in `DOS-Navigator/DNR`.

### Activation Steps (Repository Owner)
1. Apply at https://signpath.org/about/ (or submit an enrollment request via SignPath Foundation) for `https://github.com/DOS-Navigator/DNR` with approvers/reviewers listed.
2. Once approved, create a SignPath project (`dnr`) and signing policy (`release-signing`) linked to GitHub Actions workflow `.github/workflows/build-and-release.yml`.
3. Add these to **GitHub Repository Settings -> Secrets and variables -> Actions**:
   - **Secret:** `SIGNPATH_API_TOKEN`
   - **Variables:**
     - `SIGNPATH_ORGANIZATION_ID` (your SignPath organization UUID)
     - `SIGNPATH_PROJECT_SLUG` (optional, defaults to `dnr`)
     - `SIGNPATH_SIGNING_POLICY_SLUG` (optional, defaults to `release-signing`)
4. Push a new `v*` tag — the `build-windows` job automatically submits `dn-windows-x86_64.exe` and `dn-windows-i386.exe` to SignPath before publishing the GitHub Release.

## 3. Submitting False Positives to Microsoft Security Intelligence (WDSI)

If an unsigned release triggers a Defender `!ml` false positive (e.g., `Trojan:Win32/Wacatac.C!ml`):
1. Open https://www.microsoft.com/en-us/wdsi/filesubmission
2. Sign in as **Software developer** (requires a Microsoft account).
3. Upload the release executable (`dn-windows-x86_64.exe`), select **Incorrectly detected as malware/malicious**, enter the exact detection name (`Trojan:Win32/Wacatac.C!ml`), and link the public source repo (`https://github.com/DOS-Navigator/DNR`).
