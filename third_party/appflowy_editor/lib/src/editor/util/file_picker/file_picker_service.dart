import 'dart:typed_data';

// Local stand-ins for the `file_picker` package types. That plugin does not
// build against current Android SDKs and the app never uses the editor's own
// file upload UI (it supplies images itself), so it was removed.

enum FileType { any, media, image, video, audio, custom }

enum FilePickerStatus { picking, done }

class PlatformFile {
  const PlatformFile({required this.name, this.path, this.bytes, this.size = 0});

  final String name;
  final String? path;
  final Uint8List? bytes;
  final int size;
}

class FilePickerResult {
  const FilePickerResult(this.files);

  /// Picked files.
  final List<PlatformFile> files;
}

/// Abstract file picker as a service to implement dependency injection.
abstract class FilePickerService {
  Future<String?> getDirectoryPath({
    String? title,
  }) async =>
      throw UnimplementedError('getDirectoryPath() has not been implemented.');

  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
  }) async =>
      throw UnimplementedError('pickFiles() has not been implemented.');

  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    bool lockParentWindow = false,
  }) async =>
      throw UnimplementedError('saveFile() has not been implemented.');
}
