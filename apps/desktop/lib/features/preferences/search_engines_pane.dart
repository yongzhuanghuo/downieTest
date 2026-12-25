import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/sites/search_engines.dart';
import '../../macos/theme/mac_theme.dart';
import '../settings/settings_provider.dart';

/// 设置 → 搜索引擎（对齐 Downie 4：Soundcloud / TED / Vimeo / YouTube）。
class SearchEnginesPane extends ConsumerWidget {
  const SearchEnginesPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final palette = MacPalette.of(context);
    final disabled = settings.disabledSearchEngines.toSet();

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
      itemCount: kSiteSearchEngines.length,
      separatorBuilder: (_, __) => Divider(
        height: 1,
        indent: 34,
        color: palette.divider.withValues(alpha: 0.55),
      ),
      itemBuilder: (context, index) {
        final engine = kSiteSearchEngines[index];
        final enabled = !disabled.contains(engine.id);
        return InkWell(
          onTap: () => notifier.setSearchEngineEnabled(engine.id, !enabled),
          borderRadius: BorderRadius.circular(6),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            color: index.isEven
                ? palette.panel.withValues(alpha: 0.35)
                : Colors.transparent,
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: Checkbox(
                    value: enabled,
                    onChanged: (v) =>
                        notifier.setSearchEngineEnabled(engine.id, v ?? true),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
                const SizedBox(width: 8),
                _SearchEngineIcon(id: engine.id),
                const SizedBox(width: 8),
                Text(
                  engine.name,
                  style: MacText.style(
                    size: 12.5,
                    weight: FontWeight.w500,
                    color: palette.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SearchEngineIcon extends StatelessWidget {
  final String id;

  const _SearchEngineIcon({required this.id});

  @override
  Widget build(BuildContext context) {
    switch (id) {
      case 'soundcloud':
        return Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFFFF5500),
            borderRadius: BorderRadius.circular(4),
          ),
          child: const Icon(Icons.cloud, size: 14, color: Colors.white),
        );
      case 'ted':
        return Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFFE62B1E),
            borderRadius: BorderRadius.circular(3),
          ),
          child: const Text(
            'TED',
            style: TextStyle(
              fontSize: 6.5,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              letterSpacing: -0.2,
            ),
          ),
        );
      case 'vimeo':
        return Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFF1AB7EA),
            borderRadius: BorderRadius.circular(4),
          ),
          child: const Icon(Icons.play_arrow_rounded,
              size: 15, color: Colors.white),
        );
      case 'youtube':
      default:
        return Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFFFF0033),
            borderRadius: BorderRadius.circular(4),
          ),
          child: const Icon(Icons.play_arrow_rounded,
              size: 15, color: Colors.white),
        );
    }
  }
}
