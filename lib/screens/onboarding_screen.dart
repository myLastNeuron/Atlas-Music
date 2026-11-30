import 'package:flutter/material.dart';
import '../services/backup_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_transitions.dart';
import '../widgets/liquid_background.dart';

/// First-run input. Content only — parent provides [LiquidBackground].
/// Redesigned: glass card with welcome prompt, no ugly underline input,
/// premium gradient continue button, clean typographic hierarchy.
/// Elements stagger in so the card assembles rather than appearing at once.
class OnboardingContent extends StatefulWidget {
  final ValueChanged<String> onContinue;

  /// Applies the selected backup. The typed name is passed as a fallback for
  /// old backups that never stored one. Returns false when the restore failed.
  final Future<bool> Function(BackupCandidate, String)? onRestore;

  /// Null in tests and previews; the app passes [BackupService.scanBackups].
  final Future<List<BackupCandidate>> Function()? scanBackups;

  const OnboardingContent({
    super.key,
    required this.onContinue,
    this.onRestore,
    this.scanBackups,
  });

  @override
  State<OnboardingContent> createState() => _OnboardingContentState();
}

class _OnboardingContentState extends State<OnboardingContent>
    with SingleTickerProviderStateMixin {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  late final AnimationController _in;
  late final Animation<double> _fade;
  late final Animation<Offset> _rise;

  List<BackupCandidate> _backups = const [];
  int _selected = 0;
  bool _restoring = false;
  bool _backupsDismissed = false;

  @override
  void initState() {
    super.initState();
    _in = AnimationController(
      vsync: this,
      duration: AppMotion.entrance,
    )..forward();
    _fade = CurvedAnimation(parent: _in, curve: Curves.easeOutCubic);
    _rise = Tween<Offset>(begin: const Offset(0, 0.08), end: Offset.zero)
        .animate(CurvedAnimation(parent: _in, curve: Curves.easeOutCubic));
    _scanForBackups();
  }

  /// Runs in the background while the name screen is already usable. No
  /// backup means no extra UI; a failure is the same as no backup.
  Future<void> _scanForBackups() async {
    final scanner = widget.scanBackups;
    if (scanner == null || widget.onRestore == null) return;
    List<BackupCandidate> found;
    try {
      found = await scanner();
    } catch (_) {
      found = const [];
    }
    if (!mounted || found.isEmpty) return;
    setState(() {
      _backups = found;
      _selected = 0;
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    _in.dispose();
    super.dispose();
  }

  void _go() {
    if (_restoring) return;
    final v = _ctrl.text.trim();
    if (v.isEmpty) return;
    _focus.unfocus();
    widget.onContinue(v);
  }

  Future<void> _restore() async {
    final restore = widget.onRestore;
    if (_restoring || restore == null || _backups.isEmpty) return;
    setState(() => _restoring = true);
    bool ok;
    try {
      ok = await restore(_backups[_selected], _ctrl.text.trim());
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() => _restoring = false);
    if (ok) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Restore failed. Nothing was changed.')),
    );
  }

  /// Leaves the detected files exactly where they are and returns the user to
  /// the normal name → preferences flow.
  void _continueAsNew() {
    if (_restoring) return;
    setState(() => _backupsDismissed = true);
  }

  String _backupMeta(BackupCandidate candidate) {
    final backup = candidate.data;
    final exportedAt = backup.exportedAt;
    return [
      if (exportedAt != null)
        'Exported ${BackupService.formatMoment(exportedAt)}'
      else
        'Export date not recorded',
      '${backup.playlists.length} playlists '
          '(${backup.playlistSongCount} songs)',
      '${backup.likes.length} liked songs',
      '${backup.recentlyPlayed.length} history entries',
      if (backup.fetchedSongs.isNotEmpty)
        '${backup.fetchedSongs.length} fetched songs',
      if (backup.version > BackupService.currentVersion)
        'Newer Atlas format (v${backup.version}); supported data only',
    ].join('\n');
  }

  Widget _backupOption(int index) {
    final candidate = _backups[index];
    final selected = index == _selected;
    return InkWell(
      onTap: _restoring ? null : () => setState(() => _selected = index),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 18,
              color: selected ? AppColors.ink : AppColors.mute,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    candidate.data.name ?? 'Unnamed account',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _backupMeta(candidate),
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.45,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _backupCard() {
    final count = _backups.length;
    return Container(
      key: const ValueKey('backup_detected'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.mist,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.history_rounded, size: 18, color: AppColors.inkSoft),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  count == 1
                      ? 'Previous backup detected'
                      : '$count previous backups detected',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Restore your previous account, or start fresh.',
            style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
          ),
          const SizedBox(height: 6),
          for (var i = 0; i < count; i++) ...[
            if (i > 0) Divider(height: 1, color: AppColors.line),
            _backupOption(i),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton(
              key: const ValueKey('restore_backup'),
              onPressed: _restoring ? null : _restore,
              child: _restoring
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.charcoal,
                      ),
                    )
                  : const Text(
                      'Restore Previous Backup',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              key: const ValueKey('continue_new_user'),
              onPressed: _restoring ? null : _continueAsNew,
              child: const Text('Continue as New User'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _rise,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: GlassPanel(
              radius: 28,
              padding: const EdgeInsets.fromLTRB(28, 40, 28, 36),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Decorative orb.
                  Stagger(
                    index: 0,
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.action,
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.shadow,
                            blurRadius: 28,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Icon(Icons.music_note_rounded,
                          color: AppColors.charcoal, size: 32),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Stagger(
                    index: 1,
                    child: Text(
                      "What's your name?",
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: AppColors.ink,
                          ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Stagger(
                    index: 2,
                    child: Text(
                      'Your music. Your atmosphere.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColors.inkSoft,
                            fontSize: 13,
                          ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  // Glass input — no underline.
                  Stagger(
                    index: 3,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.mist,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: AppColors.line,
                        ),
                      ),
                      child: TextField(
                        key: const ValueKey('name_input'),
                        controller: _ctrl,
                        focusNode: _focus,
                        enabled: !_restoring,
                        textCapitalization: TextCapitalization.words,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: AppColors.ink,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Enter your name',
                          hintStyle: TextStyle(
                            color: AppColors.mute,
                            fontSize: 15,
                            fontWeight: FontWeight.w400,
                          ),
                          prefixIcon: Icon(
                            Icons.person_outline_rounded,
                            size: 20,
                            color: AppColors.mute,
                          ),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 16),
                        ),
                        onSubmitted: (_) => _go(),
                        textInputAction: TextInputAction.done,
                      ),
                    ),
                  ),
                  if (_backups.isNotEmpty && !_backupsDismissed) ...[
                    const SizedBox(height: 20),
                    Stagger(index: 4, child: _backupCard()),
                  ],
                  const SizedBox(height: 24),
                  // Gradient continue button.
                  Stagger(
                    index: 5,
                    child: SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          color: AppColors.action,
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.shadow,
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: ElevatedButton(
                          key: const ValueKey('name_continue'),
                          onPressed: _restoring ? null : _go,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            shadowColor: Colors.transparent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child: Text(
                            'Continue',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: AppColors.charcoal,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
