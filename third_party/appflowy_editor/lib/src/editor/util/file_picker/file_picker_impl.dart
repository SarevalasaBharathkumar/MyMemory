import 'package:appflowy_editor/src/editor/util/file_picker/file_picker_service.dart';

/// No-op picker (see file_picker_service.dart). Returns "nothing picked".
class FilePicker implements FilePickerService {
  @override
  Future<String?> getDirectoryPath({String? title}) async => null;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus p1)? onFileLoading,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
  }) async =>
      null;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    bool lockParentWindow = false,
  }) async =>
      null;
}
