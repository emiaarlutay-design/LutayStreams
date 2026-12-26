import 'package:flutter_test/flutter_test.dart';
import 'package:lutaystreams/shared/widgets/app_logo.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('AppLogo renders the bundled brand crest at the given size', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: AppLogo(size: 48))),
    );
    await tester.pump();

    final image = tester.widget<Image>(find.byType(Image));
    // cacheWidth wraps the asset provider in a ResizeImage.
    expect(image.image, isA<ResizeImage>());
    final inner = (image.image as ResizeImage).imageProvider;
    expect(inner, isA<AssetImage>());
    expect((inner as AssetImage).assetName, AppLogo.assetPath);
    final size = tester.getSize(find.byType(Image));
    expect(size, const Size(48, 48));
    expect(tester.takeException(), isNull);
  });
}
