import 'package:flutter_test/flutter_test.dart';
import 'package:jellyvideo/state/session.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('préréglages du Mode Télé', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Réglages d'une version précédente : ils deviennent « Global ».
    SharedPreferences.setMockInitialValues({
      '-.channel.excluded': ['movie:a'],
      '-.channel.ads': true,
      '-.channel.seriesShare': 40,
    });
    final s = Session();
    await s.load();
    expect(s.channelPreset, null);
    expect(s.channelExcluded, {'movie:a'});

    // Nouveau : copie des choix, puis indépendant.
    await s.addChannelPreset('Soir');
    final soir = s.channelPreset!;
    expect(s.channelExcluded, {'movie:a'});
    expect(s.channelAds, true);
    expect(s.channelSeriesShare, 40);
    await s.setChannelIncluded(['series:b'], false);
    await s.setChannelAds(false);
    await s.setChannelMidAds(false);
    await s.setChannelSlot('series:c', 0, false);
    await s.setChannelKinds(movies: false);
    await s.setChannelNext('series:c', 'ep2');

    await s.setChannelPreset(null);
    expect(s.channelExcluded, {'movie:a'});
    expect(s.channelAds, true);
    expect(s.channelMidAds, true);
    expect(s.channelMovies, true);
    expect(s.channelSlotsOf('series:c'), Session.allSlots);
    // Chacun sa progression.
    expect(s.channelNext, isEmpty);
    await s.setChannelNext('series:c', 'ep9');
    await s.setChannelPosition('ep9', const Duration(seconds: 50));

    // Relu au prochain lancement.
    await s.setChannelPreset(soir);
    final again = Session();
    await again.load();
    expect(again.channelPreset, soir);
    expect(again.channelExcluded, {'movie:a', 'series:b'});
    expect(again.channelSlotsOf('series:c'), {1, 2, 3});
    expect(again.channelMovies, false);
    expect(again.channelNext['series:c'], 'ep2');
    expect(again.channelPosition('ep9'), null);

    await again.renameChannelPreset(soir, 'Nuit');
    expect(again.channelPresets.single.name, 'Nuit');
    await again.resetChannel();
    expect(again.channelPreset, soir);
    expect(again.channelNext, isEmpty);
    await again.removeChannelPreset(soir);
    expect(again.channelPreset, null);
    expect(again.channelPresets, isEmpty);
    expect(again.channelExcluded, {'movie:a'});
    expect(again.channelNext['series:c'], 'ep9');
    final p = await SharedPreferences.getInstance();
    expect(p.getKeys().where((k) => k.contains(soir)), isEmpty);
  });

  test(
    'progression commune de la version 1.20, séparée une seule fois',
    () async {
      SharedPreferences.setMockInitialValues({
        'server': 'http://127.0.0.1:1',
        'token': 'x',
        'userId': 'u',
        'u.channel.presets': '[{"id":"s","name":"Soir"}]',
        'u.channel.presetUsed': 's',
        'u.channel.next': '{"series:c":"ep3"}',
        'u.channel.current': 'ep3',
        'u.channel.pos': '{"ep3":70}',
        'u.channel.done': ['movie:z'],
      });
      final s = Session();
      await s.load();
      expect(s.channelPreset, 's');
      expect(s.channelNext, {'series:c': 'ep3'});
      expect(s.channelCurrent, 'ep3');
      expect(s.channelPosition('ep3'), const Duration(seconds: 70));
      expect(s.channelDone, {'movie:z'});

      await s.setChannelNext('series:c', 'ep4');
      final again = Session();
      await again.load();
      expect(again.channelNext, {'series:c': 'ep4'});
      await again.setChannelPreset(null);
      expect(again.channelNext, {'series:c': 'ep3'});
      expect(again.channelCurrent, 'ep3');
    },
  );
}
