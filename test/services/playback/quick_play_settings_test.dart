import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/services/playback/quick_play_settings.dart';

void main() {
  Future<void> arrange(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    QuickPlaySettings.enabled.value = false;
  }

  test('absent key on a fresh install defaults to true and persists it',
      () async {
    await arrange({});
    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('quickPlayEnabled'), isTrue);
  });

  test('absent key on an existing install now defaults to true and persists it',
      () async {
    await arrange({'home_intro_seen': true});
    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('quickPlayEnabled'), isTrue);
  });

  test('an explicit legacy stored false stays false', () async {
    await arrange({'quickPlayEnabled': false});
    QuickPlaySettings.enabled.value = true;
    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isFalse);
  });

  test('an explicit versioned stored false stays false', () async {
    await arrange({
      'quickPlayEnabled': false,
      'quickPlaySettingsVersion': QuickPlaySettings.version,
    });
    QuickPlaySettings.enabled.value = true;
    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isFalse);
  });

  test('an explicit stored true stays true', () async {
    await arrange({'quickPlayEnabled': true});
    QuickPlaySettings.enabled.value = false;
    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isTrue);
  });

  test('setEnabled persists, notifies, and writes version 2', () async {
    await arrange({'quickPlayEnabled': false});
    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isFalse);
    var notified = 0;
    void listener() => notified++;
    QuickPlaySettings.enabled.addListener(listener);
    addTearDown(() => QuickPlaySettings.enabled.removeListener(listener));
    await QuickPlaySettings.setEnabled(true);
    expect(notified, 1);
    expect(QuickPlaySettings.enabled.value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('quickPlayEnabled'), isTrue);
    expect(prefs.getInt('quickPlaySettingsVersion'), 2);
    await QuickPlaySettings.setEnabled(false);
    expect(notified, 2);
    expect(QuickPlaySettings.enabled.value, isFalse);
    expect(prefs.getBool('quickPlayEnabled'), isFalse);
    expect(prefs.getInt('quickPlaySettingsVersion'), 2);
  });

  test('load bumps version to 2 and is stable across reloads', () async {
    await arrange({
      'quickPlayEnabled': false,
      'quickPlaySettingsVersion': 1,
    });
    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('quickPlaySettingsVersion'), 2);

    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isFalse);
    expect(prefs.getBool('quickPlayEnabled'), isFalse);
    expect(prefs.getInt('quickPlaySettingsVersion'), 2);
  });

  test('fresh-install default is stable across reloads even if legacy signal set',
      () async {
    await arrange({});
    await QuickPlaySettings.load();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('quickPlayEnabled'), isTrue);
    expect(prefs.getInt('quickPlaySettingsVersion'), 2);
    await prefs.setBool('home_intro_seen', true);
    QuickPlaySettings.enabled.value = false;
    await QuickPlaySettings.load();
    expect(QuickPlaySettings.enabled.value, isTrue);
    expect(prefs.getBool('quickPlayEnabled'), isTrue);
  });
}
