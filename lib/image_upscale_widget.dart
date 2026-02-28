import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart' show kIsWeb, compute;

bool get _isDesktop =>
    !kIsWeb &&
    (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

/// 在 isolate 中执行图片放大，避免阻塞 UI
class _UpscaleParams {
  final Uint8List imageBytes;
  final int targetWidth;
  final int targetHeight;
  final String format;
  final int jpegQuality;

  _UpscaleParams({
    required this.imageBytes,
    required this.targetWidth,
    required this.targetHeight,
    required this.format,
    required this.jpegQuality,
  });
}

class _UpscaleResult {
  final List<int> outputBytes;
  final int width;
  final int height;

  _UpscaleResult({
    required this.outputBytes,
    required this.width,
    required this.height,
  });
}

_UpscaleResult _upscaleInIsolate(_UpscaleParams params) {
  final originalImage = img.decodeImage(params.imageBytes);
  if (originalImage == null) {
    throw Exception('无法解码图片');
  }

  // 使用三次插值进行高质量放大
  final upscaled = img.copyResize(
    originalImage,
    width: params.targetWidth,
    height: params.targetHeight,
    interpolation: img.Interpolation.cubic,
  );

  // 可选：轻微锐化以提升放大后的清晰度
  final sharpened = img.adjustColor(upscaled, contrast: 1.05);

  List<int> outputBytes;
  switch (params.format) {
    case 'JPEG':
      outputBytes = img.encodeJpg(sharpened, quality: params.jpegQuality);
      break;
    case 'PNG':
      outputBytes = img.encodePng(sharpened);
      break;
    default:
      outputBytes = img.encodePng(sharpened);
  }

  return _UpscaleResult(
    outputBytes: outputBytes,
    width: params.targetWidth,
    height: params.targetHeight,
  );
}

class ImageUpscaleWidget extends StatefulWidget {
  final File imageFile;
  final Size imageSize;

  const ImageUpscaleWidget({
    super.key,
    required this.imageFile,
    required this.imageSize,
  });

  @override
  State<ImageUpscaleWidget> createState() => _ImageUpscaleWidgetState();
}

class _ImageUpscaleWidgetState extends State<ImageUpscaleWidget> {
  double _scaleFactor = 2.0;
  bool _isProcessing = false;
  String _outputFormat = 'PNG';
  int _jpegQuality = 95;
  bool _useCustomSize = false;
  late TextEditingController _widthController;
  late TextEditingController _heightController;
  bool _lockAspectRatio = true;

  static const List<double> _presetScales = [1.5, 2.0, 3.0, 4.0];

  @override
  void initState() {
    super.initState();
    _widthController = TextEditingController(
      text: (widget.imageSize.width * _scaleFactor).toInt().toString(),
    );
    _heightController = TextEditingController(
      text: (widget.imageSize.height * _scaleFactor).toInt().toString(),
    );
  }

  @override
  void dispose() {
    _widthController.dispose();
    _heightController.dispose();
    super.dispose();
  }

  int get _targetWidth {
    if (_useCustomSize) {
      return int.tryParse(_widthController.text) ??
          (widget.imageSize.width * _scaleFactor).toInt();
    }
    return (widget.imageSize.width * _scaleFactor).toInt();
  }

  int get _targetHeight {
    if (_useCustomSize) {
      return int.tryParse(_heightController.text) ??
          (widget.imageSize.height * _scaleFactor).toInt();
    }
    return (widget.imageSize.height * _scaleFactor).toInt();
  }

  void _onScaleChanged(double scale) {
    setState(() {
      _scaleFactor = scale;
      _useCustomSize = false;
      _widthController.text = (widget.imageSize.width * scale).toInt().toString();
      _heightController.text = (widget.imageSize.height * scale).toInt().toString();
    });
  }

  void _onWidthChanged(String value) {
    if (!_lockAspectRatio) return;
    final w = int.tryParse(value);
    if (w != null && w > 0) {
      final aspectRatio = widget.imageSize.width / widget.imageSize.height;
      final h = (w / aspectRatio).round();
      _heightController.text = h.toString();
    }
  }

  void _onHeightChanged(String value) {
    if (!_lockAspectRatio) return;
    final h = int.tryParse(value);
    if (h != null && h > 0) {
      final aspectRatio = widget.imageSize.width / widget.imageSize.height;
      final w = (h * aspectRatio).round();
      _widthController.text = w.toString();
    }
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _formatPixelCount(int width, int height) {
    final mp = (width * height) / 1000000;
    if (mp >= 1) return '${mp.toStringAsFixed(1)} MP';
    return '${(width * height / 1000).toStringAsFixed(0)} KP';
  }

  Future<void> _upscaleAndSave() async {
    final targetW = _targetWidth;
    final targetH = _targetHeight;

    if (targetW <= 0 || targetH <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入有效的目标尺寸')),
      );
      return;
    }

    if (targetW > 16384 || targetH > 16384) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('目标尺寸不能超过 16384 像素')),
      );
      return;
    }

    // 弹出保存对话框
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('保存放大图片'),
        content: Text('将图片从 ${widget.imageSize.width.toInt()}x${widget.imageSize.height.toInt()} '
            '放大到 ${targetW}x$targetH'),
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
            style: TextButton.styleFrom(foregroundColor: Colors.orange),
            child: const Text('覆盖原文件'),
          ),
        ],
      ),
    );

    if (result == null || result == 'cancel') return;

    setState(() => _isProcessing = true);

    try {
      final bytes = await widget.imageFile.readAsBytes();
      final ext = _outputFormat == 'JPEG' ? 'jpg' : 'png';

      // 在 isolate 中执行耗时的放大操作
      final upscaleResult = await compute(
        _upscaleInIsolate,
        _UpscaleParams(
          imageBytes: bytes,
          targetWidth: targetW,
          targetHeight: targetH,
          format: _outputFormat,
          jpegQuality: _jpegQuality,
        ),
      );

      late File file;
      late String filePath;

      if (result == 'overwrite') {
        file = widget.imageFile;
        filePath = file.path;
        await file.writeAsBytes(upscaleResult.outputBytes);
      } else {
        if (_isDesktop) {
          final savePath = await FilePicker.platform.saveFile(
            dialogTitle: '选择保存路径',
            fileName: 'upscaled_${targetW}x${targetH}_${DateTime.now().millisecondsSinceEpoch}.$ext',
            type: FileType.custom,
            allowedExtensions: _outputFormat == 'JPEG' ? ['jpg', 'jpeg'] : ['png'],
          );
          if (savePath == null) {
            setState(() => _isProcessing = false);
            return;
          }
          filePath = savePath;
          if (!filePath.toLowerCase().endsWith('.$ext') &&
              !(_outputFormat == 'JPEG' && filePath.toLowerCase().endsWith('.jpeg'))) {
            filePath = '$filePath.$ext';
          }
          file = File(filePath);
          await file.writeAsBytes(upscaleResult.outputBytes);
        } else {
          final directory = await getApplicationDocumentsDirectory();
          final timestamp = DateTime.now().millisecondsSinceEpoch.toString();
          filePath = '${directory.path}/upscaled_${targetW}x${targetH}_$timestamp.$ext';
          file = File(filePath);
          await file.writeAsBytes(upscaleResult.outputBytes);
        }
      }

      if (mounted) {
        final actualSize = await file.length();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result == 'overwrite'
                ? '放大图片已覆盖保存 (${_formatFileSize(actualSize)})'
                : '放大图片已保存至: $filePath (${_formatFileSize(actualSize)})'),
            duration: const Duration(seconds: 3),
            action: SnackBarAction(
              label: '查看',
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (context) => AlertDialog(
                    content: Image.file(file, filterQuality: FilterQuality.high),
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
          SnackBar(content: Text('放大保存失败: $e')),
        );
      }
    } finally {
      setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _buildControlPanel(),
        Expanded(
          child: _isProcessing
              ? const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 16),
                      Text('正在处理图片放大，请稍候...'),
                    ],
                  ),
                )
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

  Widget _buildScaleChip(double scale) {
    final isSelected = !_useCustomSize && _scaleFactor == scale;
    final label = '${scale}x';
    return GestureDetector(
      onTap: () => _onScaleChanged(scale),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? Colors.deepPurple : Colors.grey[300],
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: isSelected ? Colors.white : Colors.black87,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildControlPanel() {
    final origW = widget.imageSize.width.toInt();
    final origH = widget.imageSize.height.toInt();
    final targetW = _targetWidth;
    final targetH = _targetHeight;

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
          // 原始尺寸信息
          Row(
            children: [
              Text(
                '原始: ${origW}x$origH',
                style: const TextStyle(fontSize: 13, color: Colors.grey),
              ),
              const SizedBox(width: 8),
              Text(
                _formatPixelCount(origW, origH),
                style: const TextStyle(fontSize: 13, color: Colors.grey),
              ),
              const Spacer(),
              Icon(Icons.arrow_forward, size: 16, color: Colors.deepPurple[300]),
              const SizedBox(width: 8),
              Text(
                '目标: ${targetW}x$targetH',
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.deepPurple[700],
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _formatPixelCount(targetW, targetH),
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.deepPurple[700],
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // 放大倍数快捷选择
          Row(
            children: [
              const Text('倍数:', style: TextStyle(fontSize: 14)),
              const SizedBox(width: 8),
              ..._presetScales.map((s) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: _buildScaleChip(s),
                  )),
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () {
                  setState(() => _useCustomSize = true);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: _useCustomSize ? Colors.deepPurple : Colors.grey[300],
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    '自定义',
                    style: TextStyle(
                      fontSize: 13,
                      color: _useCustomSize ? Colors.white : Colors.black87,
                      fontWeight: _useCustomSize ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                ),
              ),
            ],
          ),

          // 自定义尺寸输入
          if (_useCustomSize) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('宽:', style: TextStyle(fontSize: 14)),
                const SizedBox(width: 8),
                SizedBox(
                  width: 80,
                  child: TextField(
                    controller: _widthController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      border: OutlineInputBorder(),
                    ),
                    style: const TextStyle(fontSize: 14),
                    onChanged: _onWidthChanged,
                  ),
                ),
                const SizedBox(width: 12),
                const Text('高:', style: TextStyle(fontSize: 14)),
                const SizedBox(width: 8),
                SizedBox(
                  width: 80,
                  child: TextField(
                    controller: _heightController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      border: OutlineInputBorder(),
                    ),
                    style: const TextStyle(fontSize: 14),
                    onChanged: _onHeightChanged,
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: Icon(
                    _lockAspectRatio ? Icons.lock : Icons.lock_open,
                    size: 20,
                    color: _lockAspectRatio ? Colors.deepPurple : Colors.grey,
                  ),
                  tooltip: _lockAspectRatio ? '已锁定宽高比' : '宽高比已解锁',
                  onPressed: () {
                    setState(() => _lockAspectRatio = !_lockAspectRatio);
                  },
                ),
                Text(
                  _lockAspectRatio ? '锁定比例' : '自由比例',
                  style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),

          // 输出格式 + 保存
          Row(
            children: [
              const Text('格式:', style: TextStyle(fontSize: 14)),
              const SizedBox(width: 8),
              DropdownButton<String>(
                value: _outputFormat,
                isDense: true,
                underline: Container(height: 1, color: Colors.deepPurple),
                items: const [
                  DropdownMenuItem(value: 'PNG', child: Text('PNG', style: TextStyle(fontSize: 14))),
                  DropdownMenuItem(value: 'JPEG', child: Text('JPEG', style: TextStyle(fontSize: 14))),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _outputFormat = value);
                },
              ),
              if (_outputFormat == 'JPEG') ...[
                const SizedBox(width: 12),
                const Text('质量:', style: TextStyle(fontSize: 14)),
                SizedBox(
                  width: 100,
                  child: Slider(
                    value: _jpegQuality.toDouble(),
                    min: 50,
                    max: 100,
                    divisions: 10,
                    label: '$_jpegQuality%',
                    onChanged: (v) => setState(() => _jpegQuality = v.toInt()),
                  ),
                ),
                Text('$_jpegQuality%', style: const TextStyle(fontSize: 13)),
              ],
              const Spacer(),
              ElevatedButton.icon(
                onPressed: _isProcessing ? null : _upscaleAndSave,
                icon: const Icon(Icons.zoom_in, size: 18),
                label: const Text('放大并保存'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.deepPurple,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                ),
              ),
            ],
          ),

          // 提示信息
          const SizedBox(height: 6),
          Text(
            '提示: 使用三次插值算法放大图片，适合需要提升分辨率的场景。放大倍数越大，处理时间越长。',
            style: TextStyle(fontSize: 11, color: Colors.orange[700]),
          ),
        ],
      ),
    );
  }
}
