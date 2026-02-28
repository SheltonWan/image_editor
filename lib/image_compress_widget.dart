import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

bool get _isDesktop =>
    !kIsWeb &&
    (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

class ImageCompressWidget extends StatefulWidget {
  final File imageFile;
  final Size imageSize;

  const ImageCompressWidget({
    super.key,
    required this.imageFile,
    required this.imageSize,
  });

  @override
  State<ImageCompressWidget> createState() => _ImageCompressWidgetState();
}

class _ImageCompressWidgetState extends State<ImageCompressWidget> {
  double _quality = 80;
  bool _isCompressing = false;
  int? _originalFileSize;
  int? _actualCompressedSize;
  String _outputFormat = 'JPEG';

  // 支持的所有输出格式
  static const List<String> _allFormats = [
    'JPEG', 'PNG', 'BMP', 'GIF', 'TIFF', 'TGA', 'ICO',
  ];

  // 支持质量参数的格式
  static const List<String> _qualityFormats = ['JPEG'];

  // 格式对应的文件扩展名
  static const Map<String, String> _formatExtensions = {
    'JPEG': 'jpg',
    'PNG': 'png',
    'BMP': 'bmp',
    'GIF': 'gif',
    'TIFF': 'tiff',
    'TGA': 'tga',
    'ICO': 'ico',
  };

  // 格式说明
  static const Map<String, String> _formatDescriptions = {
    'JPEG': '有损压缩，文件最小，适合照片',
    'PNG': '无损压缩，支持透明',
    'BMP': '无压缩位图，文件较大',
    'GIF': '256色，支持动画',
    'TIFF': '高质量，适合印刷',
    'TGA': '无损，游戏/3D常用',
    'ICO': '图标格式(≤256px)',
  };

  @override
  void initState() {
    super.initState();
    _loadOriginalFileSize();
  }

  @override
  void didUpdateWidget(covariant ImageCompressWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageFile.path != widget.imageFile.path) {
      _loadOriginalFileSize();
    }
  }

  Future<void> _loadOriginalFileSize() async {
    final size = await widget.imageFile.length();
    setState(() {
      _originalFileSize = size;
      _actualCompressedSize = null;
    });
    _previewCompress();
  }

  Future<void> _previewCompress() async {
    try {
      final bytes = await widget.imageFile.readAsBytes();
      final originalImage = img.decodeImage(bytes);
      if (originalImage == null) return;

      final compressedBytes = _encodeImage(originalImage);

      if (mounted) {
        setState(() {
          _actualCompressedSize = compressedBytes.length;
        });
      }
    } catch (_) {}
  }

  List<int> _encodeImage(img.Image image) {
    switch (_outputFormat) {
      case 'JPEG':
        return img.encodeJpg(image, quality: _quality.toInt());
      case 'PNG':
        return img.encodePng(image);
      case 'BMP':
        return img.encodeBmp(image);
      case 'GIF':
        return img.encodeGif(image);
      case 'TIFF':
        return img.encodeTiff(image);
      case 'TGA':
        return img.encodeTga(image);
      case 'ICO':
        return img.encodeIco(image);
      default:
        return img.encodePng(image);
    }
  }

  String get _fileExtension => _formatExtensions[_outputFormat] ?? 'png';

  List<String> get _allowedSaveExtensions {
    final ext = _fileExtension;
    if (ext == 'jpg') return ['jpg', 'jpeg'];
    return [ext];
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _compressionRatio() {
    if (_originalFileSize == null || _actualCompressedSize == null) return '';
    final ratio = (1 - _actualCompressedSize! / _originalFileSize!) * 100;
    return '压缩率: ${ratio.toStringAsFixed(1)}%';
  }

  Future<void> _compressAndSave() async {
    // 弹出对话框让用户选择保存方式
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('保存压缩图片'),
        content: const Text('请选择保存方式'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'cancel'),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'new'),
            child: const Text('另存为新文件'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'overwrite'),
            style: TextButton.styleFrom(
              foregroundColor: Colors.orange,
            ),
            child: const Text('覆盖原文件'),
          ),
        ],
      ),
    );

    if (result == null || result == 'cancel') return;

    setState(() => _isCompressing = true);

    try {
      final bytes = await widget.imageFile.readAsBytes();
      final originalImage = img.decodeImage(bytes);

      if (originalImage == null) {
        throw Exception('无法解码图片');
      }

      // 编码压缩（保持原始分辨率）
      final compressedBytes = _encodeImage(originalImage);
      final extension = _fileExtension;

      late File file;
      late String filePath;

      if (result == 'overwrite') {
        file = widget.imageFile;
        filePath = file.path;
        await file.writeAsBytes(compressedBytes);
      } else {
        if (_isDesktop) {
          final savePath = await FilePicker.platform.saveFile(
            dialogTitle: '选择保存路径',
            fileName: 'compressed_${DateTime.now().millisecondsSinceEpoch}.$extension',
            type: FileType.custom,
            allowedExtensions: _allowedSaveExtensions,
          );
          if (savePath == null) {
            setState(() => _isCompressing = false);
            return;
          }
          filePath = savePath;
          if (!_allowedSaveExtensions.any(
              (ext) => filePath.toLowerCase().endsWith('.$ext'))) {
            filePath = '$filePath.$extension';
          }
          file = File(filePath);
          await file.writeAsBytes(compressedBytes);
        } else {
          final directory = await getApplicationDocumentsDirectory();
          final timestamp = DateTime.now().millisecondsSinceEpoch.toString();
          filePath = '${directory.path}/compressed_$timestamp.$extension';
          file = File(filePath);
          await file.writeAsBytes(compressedBytes);
        }
      }

      if (mounted) {
        final actualSize = await file.length();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result == 'overwrite'
                ? '压缩图片已覆盖保存 (${_formatFileSize(actualSize)})'
                : '压缩图片已保存至: $filePath (${_formatFileSize(actualSize)})'),
            duration: const Duration(seconds: 3),
            action: SnackBarAction(
              label: '查看',
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (context) => AlertDialog(
                    content: Image.file(file),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('压缩保存失败: $e')),
        );
      }
    } finally {
      setState(() => _isCompressing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // 压缩控制面板
        _buildControlPanel(),
        // 图片预览
        Expanded(
          child: _isCompressing
              ? const Center(child: CircularProgressIndicator())
              : Center(
                  child: Image.file(
                    widget.imageFile,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildPresetChip(String label, int quality) {
    final isSelected = _quality.toInt() == quality;
    return GestureDetector(
      onTap: () {
        setState(() => _quality = quality.toDouble());
        _previewCompress();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected ? Colors.blue : Colors.grey[300],
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: isSelected ? Colors.white : Colors.black87,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildControlPanel() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.grey[100],
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 文件信息
          if (_originalFileSize != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Text(
                    '原始: ${_formatFileSize(_originalFileSize!)}',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${widget.imageSize.width.toInt()} x ${widget.imageSize.height.toInt()}',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const Spacer(),
                  if (_actualCompressedSize != null) ...[
                    Text(
                      '压缩后: ${_formatFileSize(_actualCompressedSize!)}',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.blue[700],
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _compressionRatio(),
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.green[700],
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),

          // 输出格式 + 保存
          Row(
            children: [
              const Text('格式:', style: TextStyle(fontSize: 14)),
              const SizedBox(width: 12),
              DropdownButton<String>(
                value: _outputFormat,
                isDense: true,
                underline: Container(height: 1, color: Colors.blue),
                items: _allFormats.map((format) {
                  return DropdownMenuItem(
                    value: format,
                    child: Text(format, style: const TextStyle(fontSize: 14)),
                  );
                }).toList(),
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _outputFormat = value);
                    _previewCompress();
                  }
                },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _formatDescriptions[_outputFormat] ?? '',
                  style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: _isCompressing ? null : _compressAndSave,
                icon: const Icon(Icons.save, size: 18),
                label: const Text('保存'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),

          // 压缩档位快捷按钮（仅支持质量参数的格式）
          if (_qualityFormats.contains(_outputFormat)) ...[
            Row(
              children: [
                const Text('档位:', style: TextStyle(fontSize: 14)),
                const SizedBox(width: 8),
                _buildPresetChip('极限', 5),
                const SizedBox(width: 6),
                _buildPresetChip('低质量', 20),
                const SizedBox(width: 6),
                _buildPresetChip('中等', 50),
                const SizedBox(width: 6),
                _buildPresetChip('高质量', 80),
                const SizedBox(width: 6),
                _buildPresetChip('无损', 100),
              ],
            ),
            const SizedBox(height: 4),
            // 质量滑块
            Row(
              children: [
                const Text('质量:', style: TextStyle(fontSize: 14)),
                Expanded(
                  child: Slider(
                    value: _quality,
                    min: 1,
                    max: 100,
                    divisions: 99,
                    label: '${_quality.toInt()}%',
                    onChanged: (value) {
                      setState(() => _quality = value);
                      _previewCompress();
                    },
                  ),
                ),
                SizedBox(
                  width: 45,
                  child: Text(
                    '${_quality.toInt()}%',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ],

          // 非质量控制格式的提示
          if (!_qualityFormats.contains(_outputFormat))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                _outputFormat == 'PNG' ? '提示: PNG 为无损格式，通过优化编码减小文件'
                    : _outputFormat == 'BMP' ? '提示: BMP 为无压缩格式，文件通常较大'
                    : _outputFormat == 'GIF' ? '提示: GIF 最多256色，不适合高色彩照片'
                    : _outputFormat == 'ICO' ? '提示: ICO 建议图片尺寸 ≤ 256x256'
                    : '分辨率保持不变，直接转码为 $_outputFormat 格式',
                style: TextStyle(fontSize: 12, color: Colors.orange[700]),
              ),
            ),
        ],
      ),
    );
  }
}
