import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../desktop/window.dart';
import '../desktop/windows_channel.dart';
import '../state/app_info.dart';
import 'installer.dart';
import 'release.dart';
import 'version.dart';

/// Windows desktop updater backed by the native `dsh/windows` runner channel.
///
/// Installed copies (Inno Setup `.installed` / `unins000.exe`) launch the
/// verified `-setup.exe` silently in place and quit gracefully so the installer
/// can wait on our PID, replace binaries, and relaunch the updated app.
/// Portable copies launch the interactive setup wizard (or reveal a `.zip` in
/// Explorer when a release ships only a zip).
class WindowsUpdateInstaller implements UpdateInstaller {
  WindowsUpdateInstaller({
    MethodChannel? channel,
    String? currentVersion,
    Future<void> Function()? onQuit,
  }) : _channel = channel ?? windowsChannel,
       _currentVersion = currentVersion ?? AppInfo.version,
       _onQuit = onQuit ?? DesktopWindow.instance.quit;

  final MethodChannel _channel;
  final String _currentVersion;
  final Future<void> Function() _onQuit;

  bool? _installed;
  String? _installDir;

  Future<Map<Object?, Object?>> _fetchInstallInfo() async {
    final map = await _channel.invokeMethod<Map<Object?, Object?>>('getDesktopInstallInfo') ?? const {};
    _installed = map['installed'] == true;
    final dir = map['installDir'] as String?;
    _installDir = dir != null && dir.isNotEmpty ? dir : null;
    return map;
  }

  @override
  Future<InstalledApp> installedApp() async {
    final map = await _fetchInstallInfo();
    final parsed = AppVersion.tryParse(_currentVersion);
    return InstalledApp(
      // Desktop builds share pubspec's placeholder +1; manifests carry Android's
      // versionCode, so compare Windows releases by semver name only.
      versionName: parsed?.name ?? _currentVersion.split('+').first,
      versionCode: null,
      abi: desktopAssetKey,
      canRequestInstalls: true,
      freeBytes: (map['freeBytes'] as num?)?.toInt(),
    );
  }

  @override
  Future<bool> canRequestInstalls() async => true;

  @override
  Future<bool> openInstallPermission() async => false;

  @override
  Future<ApkInspection> inspect(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return const ApkInspection(valid: false);
    }
    final lower = path.toLowerCase();
    final isExe = lower.endsWith('.exe');
    final isZip = lower.endsWith('.zip');
    if (!isExe && !isZip) {
      return const ApkInspection(valid: false);
    }
    try {
      final raf = await file.open();
      try {
        final header = await raf.read(2);
        if (header.length < 2) return const ApkInspection(valid: false);
        final valid = isExe
            ? header[0] == 0x4D && header[1] == 0x5A // PE 'MZ'
            : header[0] == 0x50 && header[1] == 0x4B; // ZIP 'PK'
        return ApkInspection(valid: valid, samePackage: true, signatureMatches: true);
      } finally {
        await raf.close();
      }
    } on FileSystemException {
      return const ApkInspection(valid: false);
    }
  }

  @override
  Future<InstallResult> install(String path) async {
    if (path.toLowerCase().endsWith('.zip')) {
      final ok = await openWithSystemInstaller(path);
      return ok ? const InstallResult(InstallStatus.success) : const InstallResult(InstallStatus.failure);
    }
    if (_installed == null) {
      try {
        await _fetchInstallInfo();
      } on Object {
        _installed = false;
      }
    }
    final silent = _installed == true;
    try {
      final ok = await _channel.invokeMethod<bool>('launchDesktopInstaller', {
        'path': path,
        'silent': silent,
        if (silent && _installDir != null) 'installDir': _installDir,
      });
      if (ok != true) {
        return const InstallResult(InstallStatus.failure);
      }
    } on PlatformException catch (e) {
      return switch (e.code) {
        'cancelled' => InstallResult(InstallStatus.aborted, e.message),
        'invalid_pe' || 'invalid_type' || 'invalid_path' || 'not_found' => InstallResult(InstallStatus.invalid, e.message),
        _ => InstallResult(InstallStatus.failure, e.message),
      };
    }
    // Quit after returning so the controller settles state cleanly and the
    // installer's /waitpid handoff unlocks dsh_go.exe before writing files.
    unawaited(Future<void>.delayed(const Duration(milliseconds: 120), _onQuit));
    return const InstallResult(InstallStatus.success);
  }

  @override
  Future<bool> openWithSystemInstaller(String path) async {
    try {
      if (path.toLowerCase().endsWith('.exe')) {
        return await _channel.invokeMethod<bool>('launchDesktopInstaller', {'path': path, 'silent': false}) ?? false;
      }
      return await _channel.invokeMethod<bool>('revealInExplorer', {'path': path}) ?? false;
    } on Object {
      return false;
    }
  }
}
