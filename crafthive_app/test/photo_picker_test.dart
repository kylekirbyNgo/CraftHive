import 'package:crafthive/core/theme/app_theme.dart';
import 'package:crafthive/shared/widgets/photo_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A screen with one button that opens the "Take a photo / Choose from gallery" sheet.
Future<List<PhotoSource?>> _pumpSheet(WidgetTester tester, PhotoRequest request) async {
  AppText.useGoogleFonts = false;
  final results = <PhotoSource?>[];
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async => results.add(await choosePhotoSource(context, request)),
          child: const Text('Open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return results;
}

void main() {
  group('Camera or gallery sheet', () {
    testWidgets('TC-CAM01 every photo can be taken with the camera or picked from the gallery', (tester) async {
      final results = await _pumpSheet(tester, PhotoRequest.idCard);
      expect(find.text('Photo of your ID'), findsOneWidget);
      expect(find.textContaining('all four corners'), findsOneWidget);
      expect(find.text('Take a photo'), findsOneWidget);
      expect(find.text('Choose from gallery'), findsOneWidget);
      // Camera first for an ID: it is usually photographed on the spot.
      expect(tester.getTopLeft(find.text('Take a photo')).dy, lessThan(tester.getTopLeft(find.text('Choose from gallery')).dy));

      await tester.tap(find.text('Take a photo'));
      await tester.pumpAndSettle();
      expect(results.single, PhotoSource.camera);
    });

    testWidgets('TC-CAM02 receipts list the gallery first (they are usually screenshots)', (tester) async {
      final results = await _pumpSheet(tester, PhotoRequest.receipt);
      expect(tester.getTopLeft(find.text('Choose from gallery')).dy, lessThan(tester.getTopLeft(find.text('Take a photo')).dy));
      await tester.tap(find.text('Choose from gallery'));
      await tester.pumpAndSettle();
      expect(results.single, PhotoSource.gallery);
    });

    testWidgets('TC-CAM03 profile photos open the front camera', (tester) async {
      await _pumpSheet(tester, PhotoRequest.profile);
      expect(find.text('Opens the front camera'), findsOneWidget);
      expect(PhotoRequest.profile.selfie, isTrue);
      expect(PhotoRequest.idCard.selfie, isFalse);
    });

    testWidgets('TC-CAM04 closing the sheet picks nothing', (tester) async {
      final results = await _pumpSheet(tester, PhotoRequest.chat);
      await tester.tapAt(const Offset(10, 10)); // outside the sheet
      await tester.pumpAndSettle();
      expect(results.single, isNull);
      expect(find.text('Take a photo'), findsNothing);
    });
  });

  group('Camera errors', () {
    test('TC-CAM05 a phone without a camera app is told to use the gallery', () {
      final msg = photoPickerError(PlatformException(code: 'no_available_camera'), camera: true);
      expect(msg, contains('gallery'));
    });

    test('TC-CAM06 a blocked camera or gallery says which permission to allow', () {
      expect(photoPickerError(PlatformException(code: 'camera_access_denied'), camera: true), contains('camera'));
      expect(photoPickerError(Exception('denied'), camera: false), contains('photos'));
    });

    test('TC-CAM07 nothing is recovered when the app was not closed by Android', () {
      expect(takeRecoveredPhoto(), isNull);
    });
  });
}
