import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

bool _hasAny(String text, List<String> keys) => keys.any(text.contains);

/// One plain-language sentence for a failed play attempt.
///
/// [reason] is usually `AudioPlayerService.lastFailure`, which can carry raw
/// provider text, URLs or exception strings. None of that is echoed back.
String playbackErrorMessage(String? reason, {bool podcast = false}) {
  final t = (reason ?? '').toLowerCase();
  if (_hasAny(t, const [
    'no internet',
    'offline',
    'not downloaded',
    'no connection',
    'no network',
  ])) {
    return podcast
        ? 'You\'re offline and this episode isn\'t downloaded. Connect to the internet to listen.'
        : 'You\'re offline and this song isn\'t downloaded. Connect to the internet to play it.';
  }
  if (_hasAny(t, const [
        'timeout',
        'timed out',
        'time out',
        'stalled',
        'took too long',
      ]) ||
      RegExp(r'exceeded \d+s\b').hasMatch(t)) {
    return podcast
        ? 'This episode took too long to load. Check your connection and try again.'
        : 'This song took too long to load. Check your connection and try again.';
  }
  if (_hasAny(t, const [
    'socket',
    'host lookup',
    'connection',
    'network',
    'unreachable',
    'dns',
    'connectivity',
  ])) {
    return 'Can\'t connect right now. Check your internet connection and try again.';
  }
  if (_hasAny(t, const [
    '429',
    'rate limit',
    'rate-limit',
    'too many',
    'quota',
  ])) {
    return 'Too many requests right now. Wait a minute and try again.';
  }
  if (_hasAny(t, const [
        'unavailable',
        'not available',
        'no playable source',
        'no audio',
        'no downloadable',
        'no match',
        'not found',
        'removed',
        'restricted',
        'rejected',
        'unplayable',
        'empty file',
        'all providers failed',
      ]) ||
      RegExp(r'(?:http|status|head)\s*(?:403|404|410)\b').hasMatch(t)) {
    return podcast
        ? 'This episode isn\'t available right now. Try again later.'
        : 'This song isn\'t available right now. Try again later.';
  }
  return podcast
      ? 'Couldn\'t play this episode. Please try again.'
      : 'Couldn\'t play this song. Please try again.';
}

/// Turns a raw exception into one plain-language sentence for users.
String friendlyError(Object e) {
  final t = e.toString().toLowerCase();
  if (t.contains('socketexception') ||
      t.contains('failed host lookup') ||
      t.contains('network') ||
      t.contains('connection') ||
      t.contains('timed out') ||
      t.contains('timeout')) {
    return 'Please check your internet connection and try again.';
  }
  if (t.contains('429') || t.contains('too many') || t.contains('rate limit')) {
    return 'Too many requests right now. Wait a minute and try again.';
  }
  // Only a number in status position counts: "expected 512 bytes" used to be
  // read as a server outage.
  final code = int.tryParse(
      RegExp(r'(?:status|http|code|error)[^0-9]{0,6}(\d{3})').firstMatch(t)?.group(1) ?? '');
  if (code != null && code >= 500 && code <= 599) {
    return 'The music service is having problems. Try again later.';
  }
  if (t.contains('unavailable') ||
      t.contains('not found') ||
      t.contains('no playable')) {
    return 'This isn\'t available right now. Try again later.';
  }
  return 'Something went wrong. Please try again.';
}

/// Styled error popup: a plain message, never raw technical text.
Future<void> showFriendlyError(
  BuildContext context, {
  required String title,
  required Object error,
  VoidCallback? onRetry,
}) {
  return showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(Icons.error_outline, color: AppColors.danger, size: 32),
      title: Text(title, textAlign: TextAlign.center),
      content: Text(
        friendlyError(error),
        textAlign: TextAlign.center,
        style: TextStyle(color: AppColors.inkSoft, fontSize: 15),
      ),
      actions: [
        if (onRetry != null)
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              onRetry();
            },
            child: const Text('Retry'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(onRetry == null ? 'OK' : 'Close'),
        ),
      ],
    ),
  );
}
