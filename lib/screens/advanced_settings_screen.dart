import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../media/cache_service.dart';
import '../services/backup_service.dart';
import '../services/glass_settings.dart';
import '../services/snapshot_scheduler.dart';
import '../services/storage_service.dart';
import '../services/system_permissions.dart';
import '../services/terms.dart';
import '../services/theme_settings.dart';
import '../services/user_prefs.dart';
import '../theme/app_theme.dart';
import '../widgets/app_transitions.dart';
import '../widgets/liquid_background.dart';
import '../widgets/mode_slider.dart';
import '../widgets/update_sheet.dart';

/// Advanced settings: appearance (Light / Grey / AMOLED), artwork colour in
/// the full player, the app's transparency ("glass") level, background
/// playback, the profile name and the about text.
///
/// The level lives in the theme, so moving the slider restyles every glass
/// surface in the app at once — the preview below is the real panel widget
/// over the real background, not a mock-up.
class AdvancedSettingsScreen extends StatefulWidget {
  const AdvancedSettingsScreen({super.key});

  /// What the import dialog says it will replace: when the file was made, the
  /// counts of everything that lands, and a warning that there is no undo.
  /// A static on the widget so a test can pin the wording without pumping it.
  static String describeBackup(BackupData backup) {
    return <String>[
      'This replaces your current likes, playlists, history and settings. '
          'It cannot be undone — export first if you want to keep the current '
          'library.',
      '',
      ...BackupService.summaryLines(backup),
      if (backup.version > BackupService.currentVersion) ...[
        '',
        'Made by a newer Atlas (format v${backup.version}). Only what this '
            'version understands will be restored.',
      ],
    ].join('\n');
  }

  @override
  State<AdvancedSettingsScreen> createState() => _AdvancedSettingsScreenState();
}

class _AdvancedSettingsScreenState extends State<AdvancedSettingsScreen>
    with WidgetsBindingObserver {
  final _prefs = UserPrefs();
  final _cache = CacheService();
  bool _batteryExempt = false;
  bool _fromFdroid = false;
  int _cacheBytes = 0;
  String _version = '';

  /// 'export', 'import' or 'scan' during a backup operation. Null when idle.
  String? _busy;
  bool get _transferBusy => _busy != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadBatteryStatus();
    _loadCacheSize();
    _loadVersion();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Refresh the battery row after the user returns from the system
    // "allow background" dialog.
    if (state == AppLifecycleState.resumed) {
      _loadBatteryStatus();
    }
  }

  /// Battery-optimization status for the "Background playback" row. The
  /// exemption is auto-requested once on the first run (native, in
  /// MainActivity); this row shows the state and lets the user re-request
  /// it at any time.
  Future<void> _loadBatteryStatus() async {
    final exempt =
        await SystemPermissions.instance.isIgnoringBatteryOptimizations();
    if (!mounted) return;
    if (exempt != _batteryExempt) {
      setState(() => _batteryExempt = exempt);
    }
  }

  /// The real installed version, so the About text can never drift from
  /// `pubspec.yaml`.
  Future<void> _loadVersion() async {
    final info = await PackageInfo.fromPlatform();
    if (!mounted) return;
    setState(() {
      _version = info.version;
      // F-Droid re-signs the APK, so a GitHub download can never install
      // over it — the same reason Profile hides the update row.
      _fromFdroid = info.installerStore == 'org.fdroid.fdroid';
    });
  }

  Future<void> _loadCacheSize() async {
    final bytes = await _cache.totalBytes();
    if (!mounted) return;
    setState(() => _cacheBytes = bytes);
  }

  static String _fmtBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).round()} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
    return '$bytes B';
  }

  static String _intervalLabel(Duration value) {
    if (value.inDays >= 7) return '7 days';
    return '${value.inHours} hours';
  }

  /// Frees the streamed-song cache. Explicit downloads are user intent and
  /// are passed through, so "Offline Music" keeps working.
  Future<void> _clearCache() async {
    final downloaded = await StorageService().getDownloadedSongs();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Clear cache?'),
        content: Text(
          'Removes ${_fmtBytes(_cacheBytes)} of streamed songs. '
          'Downloaded songs are kept. Cleared songs re-download when played '
          'again.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Clear', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    await _cache.clearAll(keepSongs: downloaded);
    await _loadCacheSize();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Cache cleared')),
    );
  }

  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Reset name?'),
        content: const Text('You will see the setup screen again.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Reset', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok == true) {
      await _prefs.clearName();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Name cleared. Restart app.')),
      );
    }
  }

  /// Writes history, playlists, likes, name and settings to a .json in
  /// Documents/Atlas Music. Downloaded songs stay on the device.
  Future<void> _exportBackup() async {
    if (_transferBusy) return;
    // Read both from context before the first await.
    final theme = context.read<ThemeSettings>();
    final glass = glassSettings(context);
    setState(() => _busy = 'export');
    String message = 'Could not save the backup.';
    try {
      final name = await _prefs.getName();
      final videoMode = await _prefs.getVideoMode();
      final language = await _prefs.getLanguage();
      final genres = await _prefs.getGenres();
      final artists = await _prefs.getArtists();
      final saved = await BackupService.instance.export(
        name: name,
        theme: theme,
        glass: glass,
        videoMode: videoMode,
        language: language.name,
        genres: genres,
        artists: artists,
      );
      // A denied storage permission is not a failed write: say which one it
      // was, so the user knows whether to try again or change a setting.
      message = switch (saved.outcome) {
        ExportOutcome.saved =>
          'Saved to Documents/Atlas Music: ${saved.fileName}',
        ExportOutcome.permissionDenied =>
          'Storage access was denied, so the backup was not saved.',
        ExportOutcome.unsupported => 'Export is only available on Android.',
        ExportOutcome.failed => 'Could not save the backup.',
      };
    } catch (_) {
      // Keep the failure message; export never partially changes the app.
    }
    if (!mounted) return;
    setState(() => _busy = null);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Picks a .json, shows what it will replace, then restores it.
  Future<void> _importBackup() async {
    if (_transferBusy) return;
    setState(() => _busy = 'import');
    BackupData? data;
    String? error;
    try {
      data = await BackupService.instance.pickAndParse();
    } on FormatException catch (e) {
      error = e.message;
    } on PlatformException catch (e) {
      // too_large / read_failed carry a user-facing message from native.
      error = e.message ?? 'Could not read that file.';
    } catch (_) {
      error = 'Could not read that file.';
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    if (data == null) return; // picker cancelled
    final backup = data;

    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Import this backup?'),
        content: SingleChildScrollView(
          child: Text(AdvancedSettingsScreen.describeBackup(backup)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child:
                  const Text('Replace', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _restoreBackup(data);
  }

  /// Replaces the library and settings with [data]. [BackupService.apply]
  /// snapshots the current state first and rolls it back if any write throws,
  /// so a failed restore leaves the phone unchanged.
  Future<void> _restoreBackup(BackupData data) async {
    setState(() => _busy = 'import');
    try {
      await BackupService.instance.apply(
        data,
        theme: context.read<ThemeSettings>(),
        glass: glassSettings(context),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content:
                Text('Backup restored. Restart Atlas to apply the settings.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Import failed. Nothing was changed.')),
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// Finds backups the app can read on this device, lets the user choose one,
  /// then goes through the same confirmation and rollback-safe apply as the
  /// file picker.
  Future<void> _findBackups({bool chooseNewFolder = false}) async {
    if (_transferBusy) return;
    setState(() => _busy = 'scan');
    List<BackupCandidate> found = const [];
    String? error;
    try {
      found = await BackupService.instance.scanBackups(
        requestPermission: true,
        chooseNewFolder: chooseNewFolder,
      );
    } on PlatformException catch (e) {
      if (e.code == 'cancelled') return;
      error = e.code == 'folder_access'
          ? 'Atlas can’t access that folder.'
          : 'Could not search for backups.';
    } catch (_) {
      error = 'Could not search for backups.';
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    if (!mounted) return;

    final actions = [
      TextButton(
        onPressed: () {
          Navigator.pop(context);
          _findBackups(chooseNewFolder: true);
        },
        child: const Text('Change folder'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ];
    if (found.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(error ?? 'No Atlas backups found.'),
          content: const Text('You can also select a file with Import data.'),
          actions: actions,
        ),
      );
      return;
    }
    final selected = await showDialog<BackupCandidate>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(found.length == 1
            ? 'Backup found'
            : '${found.length} backups found'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: found.length,
            separatorBuilder: (_, __) =>
                Divider(height: 1, color: AppColors.line),
            itemBuilder: (_, index) {
              final candidate = found[index];
              final backup = candidate.data;
              final when = backup.exportedAt;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history_rounded, size: 20),
                title: Text(
                  backup.name ?? 'Unnamed account',
                  style: const TextStyle(fontSize: 14),
                ),
                subtitle: Text(
                  [
                    if (when != null)
                      'Exported ${BackupService.formatMoment(when)}',
                    '${backup.playlists.length} playlists · '
                        '${backup.likes.length} liked songs',
                    '${backup.recentlyPlayed.length} history entries',
                  ].join('\n'),
                  style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                ),
                onTap: () => Navigator.pop(context, candidate),
              );
            },
          ),
        ),
        actions: actions,
      ),
    );
    if (selected == null || !mounted) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: SingleChildScrollView(
          child: Text(AdvancedSettingsScreen.describeBackup(selected.data)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child:
                  const Text('Replace', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _restoreBackup(selected.data);
  }

  /// Plain-language explanation of how the app works under the hood — no
  /// jargon, aimed at a normal listener who taps "About".
  void _showAbout() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('About Atlas Music'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'A free, open-source music player for Android. Your music, your '
                'library, your rules — built with Flutter.',
                style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
              ),
              const SizedBox(height: 16),
              _aboutSection(
                'Where the music comes from',
                'Atlas does not store or host any songs. When you search or play, '
                    'it looks tracks up on YouTube Music and YouTube, then streams '
                    'the audio straight to your phone.',
              ),
              _aboutSection(
                'Lyrics and translation',
                'Synced lyrics come from LRCLIB, a free public lyrics database, '
                    'and translation uses Google Translate. No sign-in needed.',
              ),
              _aboutSection(
                'Playlist import',
                'Importing a Spotify playlist uses your own free Spotify API '
                    'keys. They are saved only on this device.',
              ),
              _aboutSection(
                'Your data stays with you',
                'There are no accounts and no cloud sync. Your playlists, likes, '
                    'history and settings never leave your phone. Downloads are '
                    'kept on-device, capped at 1 GB and cleared after 30 days.',
              ),
              Text(
                'Version ${_version.isEmpty ? '…' : _version} · Developed by myLastNeuron · Apache 2.0 license',
                style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  /// The same terms the first-launch gate shows, readable at any time.
  void _showTerms() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text(kTermsTitle),
        content: SingleChildScrollView(
          child: Text(kTermsBody,
              style: TextStyle(fontSize: 13, color: AppColors.inkSoft)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _aboutSection(String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          const SizedBox(height: 3),
          Text(body,
              style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = glassSettings(context);
    final level = settings?.level ?? GlassSettings.defaultLevel;
    return LiquidBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon: Icon(Icons.arrow_back, color: AppColors.ink),
            onPressed: () => Navigator.pop(context),
          ),
          title: Text('Advanced settings',
              style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                  color: AppColors.ink)),
          centerTitle: true,
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
          children: [
            Text('Appearance',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink)),
            const SizedBox(height: 4),
            Text(
              'Light paper, the grey glass look, or pure black for OLED '
              'screens.',
              style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 8),
            ModeSlider(
              mode: context.watch<ThemeSettings>().mode,
              onChanged: (m) => context.read<ThemeSettings>().setMode(m),
            ),
            Divider(height: 1, color: AppColors.line),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              shape: kRowPressShape,
              value: context.watch<ThemeSettings>().artworkColor,
              onChanged: (v) =>
                  context.read<ThemeSettings>().setArtworkColor(v),
              secondary: Icon(Icons.palette_outlined,
                  size: 20, color: AppColors.inkSoft),
              title: const Text('Artwork colour in player',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              subtitle: Text(
                'The full player takes its colour from the current song’s '
                'artwork. Nothing else changes.',
                style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
              ),
            ),
            Divider(height: 24, color: AppColors.line),
            Text('Transparency',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink)),
            const SizedBox(height: 4),
            Text(
              'How much of the background shows through the app surfaces: the '
              'mini player, the sheets and the panels.',
              style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 12),
            const GlassPreview(),
            const SizedBox(height: 14),
            Slider(
              value: level,
              min: 0,
              max: 1,
              label: '${(level * 100).round()}%',
              onChanged: (v) => settings?.setLevel(v),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Transparent',
                    style: TextStyle(fontSize: 12, color: AppColors.mute)),
                Text('Translucent',
                    style: TextStyle(fontSize: 12, color: AppColors.mute)),
              ],
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => settings?.setLevel(GlassSettings.defaultLevel),
              child: const Text('Reset to default'),
            ),
            const SizedBox(height: 24),
            Text('Backup & Restore',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink)),
            const SizedBox(height: 4),
            Text(
              'Your library stays on this phone. Export a .json file to '
              'Documents/Atlas Music, or restore one already there or in '
              'Downloads.',
              style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 8),
            GlassPanel(
              radius: 20,
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  MotionPress(
                    scale: 0.99,
                    child: ListTile(
                      enabled: !_transferBusy,
                      leading: const Icon(Icons.upload_file_outlined, size: 20),
                      title: const Text('Export data',
                          style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        'History, playlists, likes, name and settings → '
                        'Documents/Atlas Music',
                        style:
                            TextStyle(fontSize: 12, color: AppColors.inkSoft),
                      ),
                      trailing: _busy == 'export'
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Icon(Icons.chevron_right, color: AppColors.mute),
                      onTap: _exportBackup,
                    ),
                  ),
                  Divider(height: 1, color: AppColors.line),
                  MotionPress(
                    scale: 0.99,
                    child: ListTile(
                      enabled: !_transferBusy,
                      leading: const Icon(Icons.file_open_outlined, size: 20),
                      title: const Text('Import data',
                          style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        'Restore an Atlas backup .json file',
                        style:
                            TextStyle(fontSize: 12, color: AppColors.inkSoft),
                      ),
                      trailing: _busy == 'import'
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Icon(Icons.chevron_right, color: AppColors.mute),
                      onTap: _importBackup,
                    ),
                  ),
                  Divider(height: 1, color: AppColors.line),
                  MotionPress(
                    scale: 0.99,
                    child: ListTile(
                      enabled: !_transferBusy,
                      leading:
                          const Icon(Icons.find_in_page_outlined, size: 20),
                      title: const Text('Find backups on device',
                          style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        'Search for backups or change the folder to scan',
                        style:
                            TextStyle(fontSize: 12, color: AppColors.inkSoft),
                      ),
                      trailing: _busy == 'scan'
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Icon(Icons.chevron_right, color: AppColors.mute),
                      onTap: _findBackups,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            ListenableBuilder(
              listenable: SnapshotScheduler.instance,
              builder: (_, __) {
                final scheduler = SnapshotScheduler.instance;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Automatic snapshots',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.action.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: AppColors.glassBorder),
                            ),
                            child: Text(
                              'Beta',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Saves a backup to Documents/Atlas Music/snapshot.json, '
                      'replacing the previous one. If a save is overdue when '
                      'you open or return to Atlas, it catches up once. Runs '
                      'only while the app is open.',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.inkSoft,
                      ),
                    ),
                    if (scheduler.snapshotBlocked) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Snapshot blocked: move or rename the existing '
                        'snapshot.json in Documents/Atlas Music, then turn '
                        'this off and on.',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.ink,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    GlassPanel(
                      radius: 20,
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          SwitchListTile(
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 16),
                            shape: kRowPressShape,
                            value: scheduler.enabled,
                            onChanged: (value) async {
                              final ok =
                                  await scheduler.setEnabled(value);
                              if (!context.mounted || !value || ok) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Storage access was denied, so automatic '
                                    'snapshots stayed off.',
                                  ),
                                ),
                              );
                            },
                            title: const Text(
                              'Save automatically',
                              style: TextStyle(fontSize: 14),
                            ),
                            subtitle: Text(
                              scheduler.enabled
                                  ? 'Every ${_intervalLabel(scheduler.interval)}'
                                  : 'Off',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.inkSoft,
                              ),
                            ),
                          ),
                          Divider(height: 1, color: AppColors.line),
                          Padding(
                            padding:
                                const EdgeInsets.fromLTRB(16, 12, 16, 14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'How often',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: scheduler.enabled
                                        ? AppColors.ink
                                        : AppColors.mute,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final option
                                        in SnapshotScheduler.intervals)
                                      ChoiceChip(
                                        label: Text(_intervalLabel(option)),
                                        selected: scheduler.interval == option,
                                        // Null disables the chip while
                                        // automatic snapshots are off.
                                        onSelected: scheduler.enabled
                                            ? (_) =>
                                                scheduler.setInterval(option)
                                            : null,
                                        // Checkmark and weight changes would
                                        // change chip widths and reflow the
                                        // Wrap, shifting the page on tap.
                                        showCheckmark: false,
                                        backgroundColor: AppColors.ink
                                            .withValues(alpha: 0.08),
                                        selectedColor: scheduler.enabled
                                            ? AppColors.action
                                            : AppColors.ink
                                                .withValues(alpha: 0.10),
                                        disabledColor: AppColors.ink
                                            .withValues(alpha: 0.04),
                                        labelStyle: TextStyle(
                                          color: !scheduler.enabled
                                              ? AppColors.mute
                                              : scheduler.interval == option
                                                  ? AppColors.charcoal
                                                  : AppColors.ink,
                                          fontWeight: FontWeight.w600,
                                        ),
                                        side: BorderSide(
                                            color: AppColors.glassBorder),
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
            GlassPanel(
              radius: 20,
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  MotionPress(
                    scale: 0.99,
                    child: ListTile(
                      leading: Icon(
                        _batteryExempt
                            ? Icons.battery_full
                            : Icons.battery_saver_outlined,
                        size: 20,
                        color: _batteryExempt ? AppColors.ink : AppColors.mute,
                      ),
                      title: const Text('Background playback',
                          style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                          _batteryExempt
                              ? 'Optimized — battery unrestricted'
                              : 'Tap to allow unrestricted background',
                          style: TextStyle(
                              fontSize: 12, color: AppColors.inkSoft)),
                      trailing: Icon(
                        _batteryExempt
                            ? Icons.check_circle
                            : Icons.chevron_right,
                        size: 18,
                        color: _batteryExempt ? AppColors.ink : AppColors.mute,
                      ),
                      onTap: () async {
                        if (_batteryExempt) return;
                        await SystemPermissions.instance
                            .requestBatteryExemption();
                        await _loadBatteryStatus();
                      },
                    ),
                  ),
                  Divider(height: 1, color: AppColors.line),
                  MotionPress(
                    scale: 0.99,
                    child: ListTile(
                      leading: const Icon(Icons.cleaning_services_outlined,
                          size: 20),
                      title: const Text('Clear cache',
                          style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        _cacheBytes > 0
                            ? '${_fmtBytes(_cacheBytes)} of streamed songs · downloads kept'
                            : 'No streamed songs cached',
                        style:
                            TextStyle(fontSize: 12, color: AppColors.inkSoft),
                      ),
                      trailing:
                          Icon(Icons.chevron_right, color: AppColors.mute),
                      onTap: _clearCache,
                    ),
                  ),
                  Divider(height: 1, color: AppColors.line),
                  MotionPress(
                    scale: 0.99,
                    child: ListTile(
                      leading: const Icon(Icons.refresh, size: 20),
                      title: const Text('Reset name',
                          style: TextStyle(fontSize: 14)),
                      trailing:
                          Icon(Icons.chevron_right, color: AppColors.mute),
                      onTap: _reset,
                    ),
                  ),
                  Divider(height: 1, color: AppColors.line),
                  MotionPress(
                    scale: 0.99,
                    child: ListTile(
                      leading: const Icon(Icons.description_outlined, size: 20),
                      title: const Text('Terms and Conditions',
                          style: TextStyle(fontSize: 14)),
                      trailing:
                          Icon(Icons.chevron_right, color: AppColors.mute),
                      onTap: _showTerms,
                    ),
                  ),
                  Divider(height: 1, color: AppColors.line),
                  MotionPress(
                    scale: 0.99,
                    child: ListTile(
                      leading: const Icon(Icons.info_outline, size: 20),
                      title:
                          const Text('About', style: TextStyle(fontSize: 14)),
                      subtitle: Text(_version.isEmpty ? '' : 'v$_version',
                          style: TextStyle(
                              fontSize: 12, color: AppColors.inkSoft)),
                      trailing:
                          Icon(Icons.chevron_right, color: AppColors.mute),
                      onTap: _showAbout,
                    ),
                  ),
                  if (!_fromFdroid) ...[
                    Divider(height: 1, color: AppColors.line),
                    MotionPress(
                      scale: 0.99,
                      child: ListTile(
                        leading:
                            const Icon(Icons.settings_backup_restore, size: 20),
                        title: const Text('Revert update',
                            style: TextStyle(fontSize: 14)),
                        subtitle: Text('Open an earlier release on GitHub',
                            style: TextStyle(
                                fontSize: 12, color: AppColors.inkSoft)),
                        trailing:
                            Icon(Icons.chevron_right, color: AppColors.mute),
                        onTap: () => showUpdateSheet(context, revert: true),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A slice of the real UI — the same glass panel, over a stand-in for album
/// art. Artwork is the backdrop transparency is judged against, so both ends
/// of the slider are visible right there. Sized to its own box, never clipped.
class GlassPreview extends StatelessWidget {
  const GlassPreview({super.key});

  static const _art = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF23232D), Color(0xFF3A2E48), Color(0xFF563F33)],
  );

  static const _thumb = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF6C5A86), Color(0xFF9A7356)],
  );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 176,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: _art,
            ),
            child: const Icon(Icons.graphic_eq,
                size: 96, color: Color(0x1FFFFFFF)),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: GlassPanel(
                radius: 22,
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            gradient: _thumb,
                          ),
                          child: const Icon(Icons.music_note,
                              size: 24, color: Colors.white),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Midnight Drive',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.ink)),
                              const SizedBox(height: 2),
                              Text('Atlas Radio · Now playing',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 12, color: AppColors.inkSoft)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppColors.action,
                          ),
                          child: Icon(Icons.pause,
                              size: 20, color: AppColors.charcoal),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: 0.42,
                        minHeight: 3,
                        backgroundColor: AppColors.ink.withValues(alpha: 0.16),
                        valueColor:
                            AlwaysStoppedAnimation<Color>(AppColors.ink),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
