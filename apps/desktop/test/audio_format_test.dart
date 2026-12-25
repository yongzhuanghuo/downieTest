import 'package:downie_test/core/ffmpeg/ffmpeg_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('normalizes preferred audio format', () {
    expect(normalizeAudioFormat('mp3'), 'mp3');
    expect(normalizeAudioFormat('M4A'), 'm4a');
    expect(normalizeAudioFormat('aac'), 'm4a');
    expect(normalizeAudioFormat('opus'), 'opus');
    expect(normalizeAudioFormat('unknown'), 'mp3');
    expect(normalizeAudioFormat(''), 'mp3');
  });
}
