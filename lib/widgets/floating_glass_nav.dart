import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'app_transitions.dart';
import 'liquid_background.dart';

/// Floating glass tab bar. The surface follows the app's transparency
/// setting, so it can be see-through or milky; the active tab
/// is a single soft white pill that glides between slots, while icons/labels
/// fade and scale in place.
class FloatingGlassNav extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const FloatingGlassNav({
    super.key,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const items = [
      (Icons.home_outlined, Icons.home, 'Home'),
      (Icons.search_outlined, Icons.search, 'Search'),
      (Icons.podcasts_outlined, Icons.podcasts, 'Podcasts'),
      (Icons.library_music_outlined, Icons.library_music, 'Library'),
      (Icons.person_outline, Icons.person, 'Profile'),
    ];
    final bottom = MediaQuery.of(context).padding.bottom;
    final pillDuration = AppMotion.dur(context, AppMotion.modal);
    // Align places the child within (parent - child) space, so the pill
    // centre lands on slot i at 2*i/(n-1) - 1, not (2*i+1)/n.
    final pillAlign = Alignment(-1 + 2 * currentIndex / (items.length - 1), 0);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 12 + bottom * 0.4),
      child: ValueListenableBuilder<bool>(
        valueListenable: playerOpenSettled,
        builder: (context, settled, _) {
          return GlassSurface(
            borderRadius: BorderRadius.circular(28),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            shadow: false,
            // The nav is exposed through almost the whole close, so it cannot
            // go frost-free during a flight without the change being visible.
            // It skips the pass only while the settled player page covers it.
            blur: !settled,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Single pill that glides to the active slot.
                Positioned.fill(
                  child: AnimatedAlign(
                    duration: pillDuration,
                    curve: AppMotion.emphasized,
                    alignment: pillAlign,
                    child: FractionallySizedBox(
                      widthFactor: 1 / items.length,
                      heightFactor: 1,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        child: DecoratedBox(
                          key: const ValueKey('nav_pill'),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            color: AppColors.ink.withValues(alpha: 0.10),
                            border: Border.all(
                                color: AppColors.ink.withValues(alpha: 0.14)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: List.generate(items.length, (i) {
                    final active = i == currentIndex;
                    final data = items[i];
                    return Expanded(
                      child: Semantics(
                        key: ValueKey('nav_$i'),
                        button: true,
                        selected: active,
                        label: data.$3,
                        excludeSemantics: true,
                        onTap: () => onTap(i),
                        child: MotionPress(
                          scale: 0.94,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onTap(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  vertical: 8, horizontal: 2),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AnimatedScale(
                                    scale: active ? 1.08 : 1,
                                    duration: AppMotion.dur(
                                        context, AppMotion.micro),
                                    curve: Curves.easeOutBack,
                                    child: Icon(active ? data.$2 : data.$1,
                                        size: 22,
                                        color: active
                                            ? AppColors.ink
                                            : AppColors.mute),
                                  ),
                                  const SizedBox(height: 2),
                                  AnimatedDefaultTextStyle(
                                    duration: AppMotion.dur(
                                        context, AppMotion.micro),
                                    curve: AppMotion.curve,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: active
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      color: active
                                          ? AppColors.ink
                                          : AppColors.mute,
                                    ),
                                    // Scale down rather than clip so all five
                                    // labels stay readable on narrow phones.
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(data.$3,
                                          maxLines: 1, softWrap: false),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
