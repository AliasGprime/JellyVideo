import 'package:flutter_test/flutter_test.dart';
import 'package:jellyvideo/state/saga.dart';

void main() {
  test('noms de saga', () {
    final k = sagaKey;
    expect(k('Toy Story'), k('Toy Story 2'));
    expect(k('Toy Story 4'), 'toy story');
    expect(k('Rocky IV'), 'rocky');
    expect(k('Shrek 2 : Le retour'), 'shrek');
    expect(
      k('Pirates of the Caribbean: The Curse of the Black Pearl'),
      'pirates of the caribbean',
    );
    expect(k('Le Parrain, 2e partie'), 'le parrain');
    expect(k('Crocodile Dundee II'), 'crocodile dundee');
    expect(k('Alien'), isNot(k('Aliens')));
    expect(k('2012'), '2012');
    expect(k('Blade Runner 2049'), 'blade runner');
  });
}
