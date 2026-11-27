import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/services/playback/autoplay_settings.dart';

void main() {
  Future<void> arrange(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    AutoplaySettings.enabled.value = false;
  }

  test('fresh install defaults on and writes it back', () async {
    await arrange({});
    await AutoplaySettings.load();
    expect(AutoplaySettings.enabled.value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('autoplayNextEnabled'), isTrue);
  });

  test('existing install (home_intro_seen true) defaults off', () async {
    await arrange({'home_intro_seen': true});
    AutoplaySettings.enabled.value = true;
    await AutoplaySettings.load();
    expect(AutoplaySettings.enabled.value, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('autoplayNextEnabled'), isFalse);
  });

  test('a stored false stays false on a fresh-looking install', () async {
    await arrange({'autoplayNextEnabled': false});
    AutoplaySettings.enabled.value = true;
    await AutoplaySettings.load();
    expect(AutoplaySettings.enabled.value, isFalse);
  });

  test('setEnabled persists and notifies', () async {
    await arrange({'home_intro_seen': true});
    await AutoplaySettings.load();
    var notified = 0;
    AutoplaySettings.enabled.addListener(() => notified++);
    await AutoplaySettings.setEnabled(true);
    expect(notified, 1);
    expect(AutoplaySettings.enabled.value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('autoplayNextEnabled'), isTrue);
  });
}
