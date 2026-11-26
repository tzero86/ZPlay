import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/services/playback/quick_play_settings.dart';

void main() {
  Future<void> arrange(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    QuickPlaySettings.enabled.value = false;
  }

  test('absent key on a fresh install defaults to true', () async {
    await arrange({});
    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('quickPlayEnabled'), isTrue);
  });

  test('absent key on an existing install defaults to false', () async {
    await arrange({'home_intro_seen': true});
    QuickPlaySettings.enabled.value = true;
    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('quickPlayEnabled'), isFalse);
  });

  test('setEnabled persists and notifies', () async {
    await arrange({'home_intro_seen': true});
    await QuickPlaySettings.load();
    var notified = 0;
    QuickPlaySettings.enabled.addListener(() => notified++);
    await QuickPlaySettings.setEnabled(true);
    expect(notified, 1);
    expect(QuickPlaySettings.enabled.value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('quickPlayEnabled'), isTrue);
  });

  test('an explicit stored false stays false on a fresh-looking install',
      () async {
    await arrange({'quickPlayEnabled': false});
    QuickPlaySettings.enabled.value = true;
    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isFalse);
  });
}
