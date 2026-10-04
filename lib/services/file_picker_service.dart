import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import 'book_parser.dart';

class FilePickerService {
  /// Lets the user pick one or more books at once.
  ///
  /// Returns the paths that the picker could actually materialise; an entry
  /// with no path (a cloud document the provider refused to copy) is dropped
  /// rather than reported, because there is nothing to import.
  Future<List<String>> pickBookFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: bookFileExtensions,
    );

    return [
      for (final file in files)
        if (file.path != null) file.path!,
    ];
  }

  /// Lets the user choose a folder to import every book from.
  Future<String?> pickBookFolder() {
    return FilePicker.getDirectoryPath(
      dialogTitle: 'Choose a folder of books',
    );
  }

  /// Picks an image to use as a book's cover.
  Future<String?> pickCoverImage() async {
    final file = await FilePicker.pickFile(type: FileType.image);
    return file?.path;
  }

  /// Whether the app may read book files straight out of shared storage.
  ///
  /// Picking single files needs no permission, because the system picker
  /// hands over a copy. Walking a folder does: from Android 11 an app sees
  /// only media files there unless it holds "All files access", and EPUB,
  /// PDF and text files are not media.
  Future<bool> hasFolderAccess() async {
    final manage = await Permission.manageExternalStorage.status;
    if (manage.isGranted) return true;
    // Reported as restricted below Android 11, where the ordinary storage
    // permission is the one that applies.
    if (manage.isRestricted) return Permission.storage.isGranted;
    return false;
  }

  /// Asks for the access [hasFolderAccess] checks. On Android 11 and later
  /// this opens the system settings page, since the permission cannot be
  /// granted from a dialog.
  Future<bool> requestFolderAccess() async {
    final manage = await Permission.manageExternalStorage.request();
    if (manage.isGranted) return true;
    if (manage.isRestricted) {
      return (await Permission.storage.request()).isGranted;
    }
    return false;
  }

  /// Picks a backup to restore. The extension filter is deliberately absent:
  /// Android's document picker hides files whose MIME type it does not know,
  /// and `.db` is one of those on many devices.
  Future<String?> pickBackupFile() async {
    final file = await FilePicker.pickFile(type: FileType.any);
    return file?.path;
  }

  /// Writes [bytes] wherever the user chooses. Returns null if they cancelled.
  Future<Uri?> saveBackup(String fileName, Uint8List bytes) {
    return FilePicker.saveFile(
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/octet-stream',
      dialogTitle: 'Save Narrately backup',
    );
  }
}
