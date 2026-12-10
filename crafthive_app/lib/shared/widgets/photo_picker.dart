import 'package:flutter/foundation.dart' show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories/order_repository.dart' show PickedImage;
import 'common.dart';
import 'craft_icon.dart';

/// Photos over this size are refused (the Storage buckets allow 5 MB).
const maxPhotoBytes = 5 * 1024 * 1024;

/// What a photo is for. It decides which camera opens, which choice is listed
/// first, how far the photo is shrunk, and the tip shown above the choices.
class PhotoRequest {
  const PhotoRequest({required this.title, this.tip, this.maxSide = 1600, this.quality = 85, this.selfie = false, this.galleryFirst = false});

  /// Heading of the "Take a photo / Choose from gallery" sheet.
  final String title;

  /// One line of advice under the heading, or null.
  final String? tip;

  /// The longest side, in pixels, after the picker shrinks the photo.
  final double maxSide;

  /// JPEG quality (0–100) used when the picker re-saves the photo.
  final int quality;

  /// Opens the front camera (profile photos) instead of the back camera.
  final bool selfie;

  /// Lists "Choose from gallery" first, for things that are usually
  /// screenshots (GCash and bank receipts).
  final bool galleryFirst;

  static const general = PhotoRequest(title: 'Add a photo');
  static const profile = PhotoRequest(title: 'Profile photo', maxSide: 600, selfie: true);
  static const listing = PhotoRequest(title: 'Listing photos', tip: 'Use good light and a plain background so your item stands out.', quality: 82);
  static const idCard = PhotoRequest(
    title: 'Photo of your ID',
    tip: 'Lay the ID flat in good light. Show all four corners, with your name and photo readable and no glare.',
    quality: 90,
  );
  static const work = PhotoRequest(title: 'Photo of your work', tip: 'Something you made yourself, in good light.');
  static const evidence = PhotoRequest(title: 'Photo or screenshot', tip: 'Show the problem clearly, for example the damage or the wrong item.');
  static const chat = PhotoRequest(title: 'Send a photo');
  static const reference = PhotoRequest(title: 'Reference photo', tip: 'A photo of what you have in mind helps the maker quote.');
  static const receipt = PhotoRequest(
    title: 'Payment proof',
    tip: 'A screenshot of your GCash or bank receipt works best. You can also take a photo of a printed receipt.',
    galleryFirst: true,
  );
}

/// Where the user wants the photo to come from.
enum PhotoSource { camera, gallery, recovered }

/// The photo picker as the screens call it; swappable in tests, where the
/// system camera and gallery cannot run.
typedef PhotoPicker = Future<PickedImage?> Function(BuildContext context, {PhotoRequest request});

final photoPickerProvider = Provider<PhotoPicker>((ref) => pickOnePhoto);

/// Asks "Take a photo" or "Choose from gallery". Returns null when the sheet is closed.
Future<PhotoSource?> choosePhotoSource(BuildContext context, PhotoRequest request, {String? gallerySubtitle}) {
  final recovered = _recovered;
  return showModalBottomSheet<PhotoSource>(
    context: context,
    builder: (ctx) {
      final camera = ListTile(
        leading: const CraftIcon(CraftIcons.camera, size: 22, color: AppColors.darkCocoa),
        title: Text('Take a photo', style: AppText.bodyStrong),
        subtitle: Text(request.selfie ? 'Opens the front camera' : 'Opens your camera', style: AppText.caption),
        onTap: () => Navigator.pop(ctx, PhotoSource.camera),
      );
      final gallery = ListTile(
        leading: const CraftIcon(CraftIcons.image, size: 22, color: AppColors.darkCocoa),
        title: Text('Choose from gallery', style: AppText.bodyStrong),
        subtitle: gallerySubtitle == null ? null : Text(gallerySubtitle, style: AppText.caption),
        onTap: () => Navigator.pop(ctx, PhotoSource.gallery),
      );
      return SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Insets.screen, Insets.lg, Insets.screen, Insets.xs),
            child: Text(request.title, style: AppText.section),
          ),
          if (request.tip != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Insets.screen, 0, Insets.screen, Insets.sm),
              child: Text(request.tip!, style: AppText.caption),
            ),
          if (recovered != null)
            ListTile(
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.memory(recovered.bytes, width: 40, height: 40, fit: BoxFit.cover, semanticLabel: 'The photo you just took'),
              ),
              title: Text('Use the photo you just took', style: AppText.bodyStrong),
              subtitle: Text('Your phone closed CraftHive while the camera was open.', style: AppText.caption),
              onTap: () => Navigator.pop(ctx, PhotoSource.recovered),
            ),
          if (request.galleryFirst) ...[gallery, camera] else ...[camera, gallery],
          const SizedBox(height: Insets.sm),
        ]),
      );
    },
  );
}

/// Takes one photo with the camera or picks one from the gallery, as the user
/// chooses. The picker shrinks it to [PhotoRequest.maxSide] pixels; photos over
/// 5 MB are refused. Returns null when the user cancels.
Future<PickedImage?> pickOnePhoto(BuildContext context, {PhotoRequest request = PhotoRequest.general}) async {
  final source = await choosePhotoSource(context, request);
  if (source == null || !context.mounted) return null;
  if (source == PhotoSource.recovered) return takeRecoveredPhoto();

  final camera = source == PhotoSource.camera;
  try {
    final f = await ImagePicker().pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      preferredCameraDevice: request.selfie ? CameraDevice.front : CameraDevice.rear,
      maxWidth: request.maxSide,
      maxHeight: request.maxSide,
      imageQuality: request.quality,
    );
    if (f == null) return null;
    final bytes = await f.readAsBytes();
    if (bytes.lengthInBytes > maxPhotoBytes) {
      if (context.mounted) showMessage(context, 'That photo is over 5 MB. Choose a smaller one.');
      return null;
    }
    return PickedImage(bytes: bytes, fileName: f.name);
  } catch (e) {
    debugPrint('CraftHive: photo picker failed (${source.name}): $e');
    if (context.mounted) showMessage(context, photoPickerError(e, camera: camera));
    return null;
  }
}

/// The message shown when the camera or the gallery would not open.
String photoPickerError(Object error, {required bool camera}) {
  if (!camera) return "We couldn't open your photos. Allow CraftHive to use your photos, then try again.";
  if (error is PlatformException && error.code == 'no_available_camera') {
    return 'No camera app is available on this phone. Choose a photo from your gallery instead.';
  }
  return "We couldn't open the camera. Allow CraftHive to use the camera in your phone's settings, then try again.";
}

// ---------------------------------------------------------------------------
// Photos taken while Android closed CraftHive
//
// While the camera app is open, Android may close CraftHive to free memory.
// The photo is then saved by the picker but never returned to the screen that
// asked for it. recoverLostPhoto() collects it when CraftHive starts again, and
// the next photo sheet offers it as "Use the photo you just took".
// ---------------------------------------------------------------------------
PickedImage? _recovered;

/// Call once at start-up (main.dart). Does nothing on other platforms.
Future<void> recoverLostPhoto() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    final lost = await ImagePicker().retrieveLostData();
    final files = lost.files;
    if (lost.isEmpty || files == null || files.isEmpty) return;
    final bytes = await files.first.readAsBytes();
    if (bytes.lengthInBytes > maxPhotoBytes) return;
    _recovered = PickedImage(bytes: bytes, fileName: files.first.name);
  } catch (e) {
    debugPrint('CraftHive: could not recover the camera photo: $e');
  }
}

/// The recovered photo, handed out once.
PickedImage? takeRecoveredPhoto() {
  final p = _recovered;
  _recovered = null;
  return p;
}
