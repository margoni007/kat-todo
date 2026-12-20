// Stamps the cat icon and version metadata into KAT-TODO.exe and flips Electron fuses.
// Runs on any OS, no Windows needed.
const fs = require('fs');
const path = require('path');
const ResEdit = require('resedit');
const { flipFuses, FuseVersion, FuseV1Options } = require('@electron/fuses');

exports.default = async function (context) {
  if (context.electronPlatformName !== 'win32') {
    console.log(`  • skipping win32 PE stamping and fuses on ${context.electronPlatformName}`);
    return;
  }

  const exePath = path.join(context.appOutDir, `${context.packager.appInfo.productFilename}.exe`);
  const rawVersion = String(context.packager.appInfo.version || '0.0.0');
  const match = rawVersion.match(/^(\d+)\.(\d+)\.(\d+)/);
  if (!match) {
    throw new Error(`Invalid app version for PE metadata: ${rawVersion}`);
  }
  const [, major, minor, patch] = match.map(Number);

  const exe = ResEdit.NtExecutable.from(fs.readFileSync(exePath), { ignoreCert: true });
  const res = ResEdit.NtExecutableResource.from(exe);
  const iconFile = ResEdit.Data.IconFile.from(fs.readFileSync(path.join(__dirname, 'build', 'icon.ico')));
  const groups = ResEdit.Resource.IconGroupEntry.fromEntries(res.entries);
  const target = groups[0] || { id: 1, lang: 1033 };
  ResEdit.Resource.IconGroupEntry.replaceIconsForResource(
    res.entries,
    target.id,
    target.lang,
    iconFile.icons.map((i) => i.data)
  );

  const vi = ResEdit.Resource.VersionInfo.fromEntries(res.entries)[0];
  if (vi) {
    const lang = { lang: 1033, codepage: 1200 };
    vi.setStringValues(lang, {
      FileDescription: 'KAT-TODO',
      ProductName: 'KAT-TODO',
      CompanyName: 'Logesh',
      OriginalFilename: 'KAT-TODO.exe',
      InternalName: 'KAT-TODO',
      LegalCopyright: '',
      FileVersion: rawVersion,
      ProductVersion: rawVersion,
    });
    vi.setFileVersion(major, minor, patch, 0, 1033);
    vi.setProductVersion(major, minor, patch, 0, 1033);
    vi.outputToResourceEntries(res.entries);
  }

  res.outputResource(exe);
  fs.writeFileSync(exePath, Buffer.from(exe.generate()));
  console.log(`  • stamped the cat icon and version ${rawVersion} into`, path.basename(exePath));

  await flipFuses(exePath, {
    version: FuseVersion.V1,
    [FuseV1Options.RunAsNode]: false,
    [FuseV1Options.EnableCookieEncryption]: true,
    [FuseV1Options.EnableNodeOptionsEnvironmentVariable]: false,
    [FuseV1Options.EnableNodeCliInspectArguments]: false,
    // Keep false while win.signAndEditExecutable is false and no ElectronAsar PE integrity
    // resource is embedded; otherwise Windows refuses to launch KAT-TODO.exe.
    [FuseV1Options.EnableEmbeddedAsarIntegrityValidation]: false,
    [FuseV1Options.OnlyLoadAppFromAsar]: true,
  });
  console.log('  • flipped Electron security fuses on', path.basename(exePath));
};
