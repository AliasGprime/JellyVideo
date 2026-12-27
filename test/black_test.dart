import 'package:flutter_test/flutter_test.dart';
import 'package:jellyvideo/player/black.dart';

void main() {
  test("photo de l'image ratée : pas une panne de lecture", () {
    expect(
      isPictureCheckError(
        'Input image format vaapi not supported by libswscale.',
      ),
      true,
    );
    expect(isPictureCheckError('Failed to open http://exemple.'), false);
    expect(isPictureCheckError('Error decoding video.'), false);
  });
}
