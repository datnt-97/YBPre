import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import '../../app/providers.dart';
import '../../core/audio/yb_audio_handler.dart';

void showEqualizerSheet(BuildContext context, WidgetRef ref) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const _EqualizerSheetContent(),
  );
}

class _EqualizerSheetContent extends ConsumerWidget {
  const _EqualizerSheetContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final handler = ref.watch(audioHandlerProvider);
    final activePreset =
        ref.watch(eqPresetProvider).asData?.value ?? EqualizerPreset.flat;
    final settings = ref.watch(settingsProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Row(
              children: [
                Icon(Icons.equalizer_rounded),
                SizedBox(width: 10),
                Text(
                  'Bộ cân bằng âm thanh (Equalizer & DSP)',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text(
              'Chế độ cài sẵn (Presets)',
              style: TextStyle(fontSize: 13, color: Colors.white70),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: EqualizerPreset.values.map((preset) {
                final selected = preset == activePreset;
                return ChoiceChip(
                  label: Text(preset.label),
                  selected: selected,
                  onSelected: (_) => handler.applyEqualizerPreset(preset),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            if (handler.hasNativeEqualizer)
              FutureBuilder<AndroidEqualizerParameters>(
                future: handler.androidEqualizer!.parameters,
                builder: (context, snapshot) {
                  if (!snapshot.hasData) {
                    return const SizedBox.shrink();
                  }
                  final params = snapshot.data!;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Tinh chỉnh dải tần (Android DSP)',
                        style: TextStyle(fontSize: 13, color: Colors.white70),
                      ),
                      const SizedBox(height: 8),
                      ...params.bands.map(
                        (band) => StreamBuilder<double>(
                          stream: band.gainStream,
                          builder: (context, gainSnap) {
                            final gain = gainSnap.data ?? 0.0;
                            final hz = band.centerFrequency.round();
                            final freqLabel = hz >= 1000
                                ? '${(hz / 1000).toStringAsFixed(1)}kHz'
                                : '${hz}Hz';
                            return Row(
                              children: [
                                SizedBox(
                                  width: 56,
                                  child: Text(
                                    freqLabel,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                Expanded(
                                  child: Slider(
                                    min: params.minDecibels,
                                    max: params.maxDecibels,
                                    value: gain.clamp(
                                      params.minDecibels,
                                      params.maxDecibels,
                                    ),
                                    onChanged: (v) async {
                                      await handler.androidEqualizer!
                                          .setEnabled(true);
                                      await band.setGain(v);
                                    },
                                  ),
                                ),
                                SizedBox(
                                  width: 44,
                                  child: Text(
                                    '${gain.toStringAsFixed(1)}dB',
                                    style: const TextStyle(fontSize: 11),
                                    textAlign: TextAlign.end,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              )
            else
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'DSP Equalizer phần cứng đa băng tần hoạt động tự động trên thiết bị Android. Các preset đã được lưu sẵn cho cấu hình của bạn.',
                  style: TextStyle(fontSize: 12.5, color: Colors.white70),
                ),
              ),
            const SizedBox(height: 12),
            const Divider(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Tăng cường âm lượng (Loudness Boost)'),
              subtitle: const Text('Cân bằng âm lượng to rõ giữa các bài'),
              value: settings.loudnessBoostEnabled,
              onChanged: settingsNotifier.setLoudnessBoostEnabled,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Bỏ qua khoảng lặng (Skip Silence)'),
              subtitle: const Text('Tự động rút gọn đoạn im lặng đầu/cuối bài'),
              value: settings.skipSilenceEnabled,
              onChanged: settingsNotifier.setSkipSilenceEnabled,
            ),
          ],
        ),
      ),
    );
  }
}
