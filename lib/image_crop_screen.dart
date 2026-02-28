import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image/image.dart' as img;
import 'crop_painter.dart';
import 'aspect_ratio_selector.dart';
import 'image_compress_widget.dart';
import 'image_upscale_widget.dart';
import 'image_remove_background_widget.dart';

bool get _isDesktop =>
    !kIsWeb &&
    (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

enum CropAspectRatio {
  ratio16x9,
  ratio4x3,
  square,
  free,
}

enum AppMode {
  select,   // 模式选择（导入图片后）
  crop,     // 裁剪模式
  compress, // 压缩模式
  upscale,  // 放大/超分辨率模式
  removeBackground, // 去背景模式
}

class ImageCropScreen extends StatefulWidget {
  const ImageCropScreen({super.key});

  @override
  State<ImageCropScreen> createState() => _ImageCropScreenState();
}

class _ImageCropScreenState extends State<ImageCropScreen> {
  File? _imageFile;
  Rect _cropRect = const Rect.fromLTWH(50, 50, 200, 200);
  CropAspectRatio _selectedAspectRatio = CropAspectRatio.free;
  final ImagePicker _picker = ImagePicker();
  Size _imageSize = Size.zero;
  bool _isLoading = false;
  AppMode _currentMode = AppMode.select;
  bool _isHCentered = false;
  bool _isVCentered = false;

  double? _getAspectRatio() {
    switch (_selectedAspectRatio) {
      case CropAspectRatio.ratio16x9:
        return 16 / 9;
      case CropAspectRatio.ratio4x3:
        return 4 / 3;
      case CropAspectRatio.square:
        return 1.0;
      case CropAspectRatio.free:
        return null;
    }
  }

  Future<void> _pickImage() async {
    try {
      File? selectedFile;
      
      // 获取上次打开的目录
      final prefs = await SharedPreferences.getInstance();
      final lastDirectory = prefs.getString('last_open_directory');
      
      // macOS 和 Windows 平台使用 file_picker，其他平台使用 image_picker
      if (Platform.isMacOS || Platform.isWindows) {
        debugPrint('${Platform.operatingSystem}: 开始选择文件...');
        debugPrint('上次打开的目录: $lastDirectory');
        
        FilePickerResult? result = await FilePicker.platform.pickFiles(
          type: FileType.image,
          allowMultiple: false,
          initialDirectory: lastDirectory,
        );
        
        debugPrint('${Platform.operatingSystem}: 文件选择结果: $result');
        
        if (result != null && result.files.single.path != null) {
          selectedFile = File(result.files.single.path!);
          debugPrint('${Platform.operatingSystem}: 选择的文件路径: ${selectedFile.path}');
          
          // 保存此次打开的目录
          final directory = selectedFile.parent.path;
          await prefs.setString('last_open_directory', directory);
          debugPrint('已保存目录: $directory');
        } else {
          debugPrint('${Platform.operatingSystem}: 未选择文件');
        }
      } else {
        final XFile? pickedFile = await _picker.pickImage(
          source: ImageSource.gallery,
        );
        
        if (pickedFile != null) {
          selectedFile = File(pickedFile.path);
        }
      }

      if (selectedFile != null) {
        setState(() {
          _imageFile = selectedFile;
          _isLoading = true;
          _currentMode = AppMode.select;
        });

        final bytes = await _imageFile!.readAsBytes();
        final image = img.decodeImage(bytes);
        if (image != null) {
          setState(() {
            _imageSize = Size(image.width.toDouble(), image.height.toDouble());
            final width = _imageSize.width * 0.8;
            final height = _imageSize.height * 0.8;
            final left = (_imageSize.width - width) / 2;
            final top = (_imageSize.height - height) / 2;
            _cropRect = Rect.fromLTWH(left, top, width, height);
            _isLoading = false;
          });
        }
      } else {
        debugPrint('未选择任何文件');
      }
    } catch (e, stackTrace) {
      debugPrint('选择图片错误: $e');
      debugPrint('堆栈跟踪: $stackTrace');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('选择图片失败: $e')),
        );
        setState(() => _isLoading = false);
      }
    }
  }

  double get _centerThreshold =>
      math.max(3.0, math.min(_imageSize.width, _imageSize.height) * 0.005);

  void _updateCenterDetection() {
    final cropCenterX = _cropRect.left + _cropRect.width / 2;
    final cropCenterY = _cropRect.top + _cropRect.height / 2;
    final imageCenterX = _imageSize.width / 2;
    final imageCenterY = _imageSize.height / 2;
    _isHCentered = (cropCenterX - imageCenterX).abs() < _centerThreshold;
    _isVCentered = (cropCenterY - imageCenterY).abs() < _centerThreshold;
  }

  void _onPanUpdate(DragUpdateDetails details, Size displaySize, Offset displayOffset) {
    final scale = displaySize.width / _imageSize.width;
    
    setState(() {
      double newLeft = _cropRect.left + details.delta.dx / scale;
      double newTop = _cropRect.top + details.delta.dy / scale;

      newLeft = newLeft.clamp(0.0, _imageSize.width - _cropRect.width);
      newTop = newTop.clamp(0.0, _imageSize.height - _cropRect.height);

      // 吸附到水平/垂直中心
      final threshold = _centerThreshold;
      final imageCenterX = _imageSize.width / 2;
      final imageCenterY = _imageSize.height / 2;
      if ((newLeft + _cropRect.width / 2 - imageCenterX).abs() < threshold) {
        newLeft = imageCenterX - _cropRect.width / 2;
      }
      if ((newTop + _cropRect.height / 2 - imageCenterY).abs() < threshold) {
        newTop = imageCenterY - _cropRect.height / 2;
      }

      _cropRect = Rect.fromLTWH(
        newLeft,
        newTop,
        _cropRect.width,
        _cropRect.height,
      );
      _updateCenterDetection();
    });
  }

  void _onCornerDrag(DragUpdateDetails details, Alignment corner, Size displaySize) {
    final scale = displaySize.width / _imageSize.width;
    final delta = details.delta / scale;
    
    setState(() {
      double newLeft = _cropRect.left;
      double newTop = _cropRect.top;
      double newWidth = _cropRect.width;
      double newHeight = _cropRect.height;
      
      if (corner.x < 0) {
        newLeft = (_cropRect.left + delta.dx).clamp(0.0, _cropRect.right - 50);
        newWidth = _cropRect.right - newLeft;
      } else {
        newWidth = (_cropRect.width + delta.dx).clamp(50.0, _imageSize.width - _cropRect.left);
      }
      
      if (corner.y < 0) {
        newTop = (_cropRect.top + delta.dy).clamp(0.0, _cropRect.bottom - 50);
        newHeight = _cropRect.bottom - newTop;
      } else {
        newHeight = (_cropRect.height + delta.dy).clamp(50.0, _imageSize.height - _cropRect.top);
      }
      
      final aspectRatio = _getAspectRatio();
      if (aspectRatio != null) {
        if ((delta.dx.abs() > delta.dy.abs())) {
          newHeight = newWidth / aspectRatio;
          if (corner.y < 0) {
            newTop = _cropRect.bottom - newHeight;
          }
        } else {
          newWidth = newHeight * aspectRatio;
          if (corner.x < 0) {
            newLeft = _cropRect.right - newWidth;
          }
        }
        
        if (newLeft < 0) {
          newLeft = 0;
          newWidth = _cropRect.right;
          newHeight = newWidth / aspectRatio;
          if (corner.y < 0) newTop = _cropRect.bottom - newHeight;
        }
        if (newTop < 0) {
          newTop = 0;
          newHeight = _cropRect.bottom;
          newWidth = newHeight * aspectRatio;
          if (corner.x < 0) newLeft = _cropRect.right - newWidth;
        }
        if (newLeft + newWidth > _imageSize.width) {
          newWidth = _imageSize.width - newLeft;
          newHeight = newWidth / aspectRatio;
          if (corner.y < 0) newTop = _cropRect.bottom - newHeight;
        }
        if (newTop + newHeight > _imageSize.height) {
          newHeight = _imageSize.height - newTop;
          newWidth = newHeight * aspectRatio;
          if (corner.x < 0) newLeft = _cropRect.right - newWidth;
        }
      }
      
      _cropRect = Rect.fromLTWH(newLeft, newTop, newWidth, newHeight);
      _updateCenterDetection();
    });
  }

  Future<void> _saveCroppedImage() async {
    if (_imageFile == null) return;

    // 弹出对话框让用户选择保存方式
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('保存图片'),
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

    setState(() {
      _isLoading = true;
    });

    try {
      final bytes = await _imageFile!.readAsBytes();
      final originalImage = img.decodeImage(bytes);

      if (originalImage != null) {
        final croppedImage = img.copyCrop(
          originalImage,
          x: _cropRect.left.toInt(),
          y: _cropRect.top.toInt(),
          width: _cropRect.width.toInt(),
          height: _cropRect.height.toInt(),
        );

        late File file;
        late String filePath;

        if (result == 'overwrite') {
          // 覆盖原文件
          file = _imageFile!;
          filePath = file.path;
          await file.writeAsBytes(img.encodePng(croppedImage));
        } else {
          // 另存为新文件
          if (_isDesktop) {
            // 桌面平台：弹出文件选择器让用户指定保存路径
            final savePath = await FilePicker.platform.saveFile(
              dialogTitle: '选择保存路径',
              fileName: 'cropped_${DateTime.now().millisecondsSinceEpoch}.png',
              type: FileType.custom,
              allowedExtensions: ['jpg', 'jpeg', 'png'],
            );
            if (savePath == null) {
              // 用户取消了保存
              setState(() { _isLoading = false; });
              return;
            }
            filePath = savePath;
            // 确保扩展名正确
            if (!filePath.toLowerCase().endsWith('.jpg') &&
                !filePath.toLowerCase().endsWith('.jpeg') &&
                !filePath.toLowerCase().endsWith('.png')) {
              filePath = '$filePath.png';
            }
            file = File(filePath);
            await file.writeAsBytes(img.encodePng(croppedImage));
          } else {
            // 移动平台：保存到应用文档目录
            final directory = await getApplicationDocumentsDirectory();
            final String timestamp = DateTime.now().millisecondsSinceEpoch.toString();
            filePath = '${directory.path}/cropped_$timestamp.png';
            file = File(filePath);
            await file.writeAsBytes(img.encodePng(croppedImage));
          }
        }

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(result == 'overwrite' 
                ? '图片已覆盖保存' 
                : '图片已保存至: $filePath'),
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
          
          // 如果覆盖了原文件，刷新显示
          if (result == 'overwrite') {
            setState(() {
              _imageFile = file;
            });
          }
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败: $e')),
        );
      }
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  void _changeAspectRatio(CropAspectRatio ratio) {
    setState(() {
      _selectedAspectRatio = ratio;
      
      if (_imageFile != null) {
        final aspectRatio = _getAspectRatio();
        if (aspectRatio != null) {
          final currentAspect = _cropRect.width / _cropRect.height;
          if ((currentAspect - aspectRatio).abs() > 0.01) {
            double newWidth = _cropRect.width;
            double newHeight = newWidth / aspectRatio;
            
            if (newHeight > _imageSize.height) {
              newHeight = _imageSize.height * 0.8;
              newWidth = newHeight * aspectRatio;
            }
            
            final newLeft = (_imageSize.width - newWidth) / 2;
            final newTop = (_imageSize.height - newHeight) / 2;
            
            _cropRect = Rect.fromLTWH(
              newLeft.clamp(0.0, _imageSize.width - newWidth),
              newTop.clamp(0.0, _imageSize.height - newHeight),
              newWidth,
              newHeight,
            );
          }
        }
      }
    });
  }

  String get _appBarTitle {
    switch (_currentMode) {
      case AppMode.select:
        return '图片处理';
      case AppMode.crop:
        return '图片裁剪';
      case AppMode.compress:
        return '图片压缩';
      case AppMode.upscale:
        return '图片放大';
      case AppMode.removeBackground:
        return '去背景/抠图';
    }
  }

  void _switchMode(AppMode mode) {
    setState(() {
      _currentMode = mode;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_appBarTitle),
        leading: _currentMode != AppMode.select && _imageFile != null
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: '返回模式选择',
                onPressed: () => _switchMode(AppMode.select),
              )
            : null,
        actions: [
          if (_imageFile != null) ...[
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '重新选择图片',
              onPressed: _isLoading ? null : _pickImage,
            ),
            if (_currentMode == AppMode.crop)
              IconButton(
                icon: const Icon(Icons.save),
                tooltip: '保存裁剪图片',
                onPressed: _isLoading ? null : _saveCroppedImage,
              ),
          ],
        ],
      ),
      body: Column(
        children: [
          // 模式选择按钮（导入图片后、在select模式下显示）
          if (_imageFile != null && _currentMode == AppMode.select)
            _buildModeSelector(),

          // 裁剪模式下显示比例选择器
          if (_imageFile != null && _currentMode == AppMode.crop)
            AspectRatioSelector(
              selectedRatio: _selectedAspectRatio,
              onRatioChanged: _changeAspectRatio,
            ),

          // 裁剪分辨率信息栏
          if (_imageFile != null && _currentMode == AppMode.crop)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: Colors.grey[200],
              child: Row(
                children: [
                  Icon(
                    Icons.photo_size_select_large,
                    size: 15,
                    color: Colors.grey[600],
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '原图 ${_imageSize.width.toInt()} × ${_imageSize.height.toInt()}',
                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                  ),
                  const SizedBox(width: 16),
                  Icon(Icons.crop, size: 15, color: Colors.blue[700]),
                  const SizedBox(width: 4),
                  Text(
                    '裁剪 ${_cropRect.width.round()} × ${_cropRect.height.round()}',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.blue[700],
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (_isHCentered || _isVCentered) ...[
                    const SizedBox(width: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.yellow[100],
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: Colors.yellow[700]!,
                          width: 0.5,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.center_focus_strong,
                            size: 12,
                            color: Colors.yellow[800],
                          ),
                          const SizedBox(width: 3),
                          Text(
                            _isHCentered && _isVCentered
                                ? '已居中'
                                : _isHCentered
                                ? '水平居中'
                                : '垂直居中',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.yellow[900],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),

          Expanded(
            child: _imageFile == null
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.image,
                          size: 100,
                          color: Colors.grey,
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          onPressed: _pickImage,
                          icon: const Icon(Icons.photo_library),
                          label: const Text('选择图片'),
                        ),
                      ],
                    ),
                  )
                : _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _buildActiveContent(),
          ),
        ],
      ),
      floatingActionButton: _imageFile == null
          ? FloatingActionButton(
              onPressed: _pickImage,
              child: const Icon(Icons.add_photo_alternate),
            )
          : null,
    );
  }

  Widget _buildModeSelector() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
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
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ElevatedButton.icon(
                onPressed: () => _switchMode(AppMode.crop),
                icon: const Icon(Icons.crop, size: 18),
                label: const Text('裁剪', style: TextStyle(fontSize: 12)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ElevatedButton.icon(
                onPressed: () => _switchMode(AppMode.compress),
                icon: const Icon(Icons.compress, size: 18),
                label: const Text('压缩', style: TextStyle(fontSize: 12)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ElevatedButton.icon(
                onPressed: () => _switchMode(AppMode.upscale),
                icon: const Icon(Icons.zoom_in, size: 18),
                label: const Text('放大', style: TextStyle(fontSize: 12)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.deepPurple,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ElevatedButton.icon(
                onPressed: () => _switchMode(AppMode.removeBackground),
                icon: const Icon(Icons.auto_fix_high, size: 18),
                label: const Text('去背景', style: TextStyle(fontSize: 12)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveContent() {
    switch (_currentMode) {
      case AppMode.select:
        // 选择模式：仅展示图片预览
        return Center(
          child: Image.file(_imageFile!, fit: BoxFit.contain, filterQuality: FilterQuality.high),
        );
      case AppMode.crop:
        return CropWidget(
          imageFile: _imageFile!,
          imageSize: _imageSize,
          cropRect: _cropRect,
          isHCentered: _isHCentered,
          isVCentered: _isVCentered,
          onPanUpdate: (details, displaySize, displayOffset) =>
              _onPanUpdate(details, displaySize, displayOffset),
          onCornerDrag: (details, corner, displaySize) =>
              _onCornerDrag(details, corner, displaySize),
        );
      case AppMode.compress:
        return ImageCompressWidget(
          imageFile: _imageFile!,
          imageSize: _imageSize,
        );
      case AppMode.upscale:
        return ImageUpscaleWidget(
          imageFile: _imageFile!,
          imageSize: _imageSize,
        );
      case AppMode.removeBackground:
        return ImageRemoveBackgroundWidget(
          imageFile: _imageFile!,
          imageSize: _imageSize,
        );
    }
  }
}

class CropWidget extends StatelessWidget {
  final File imageFile;
  final Size imageSize;
  final Rect cropRect;
  final bool isHCentered;
  final bool isVCentered;
  final Function(DragUpdateDetails, Size, Offset) onPanUpdate;
  final Function(DragUpdateDetails, Alignment, Size) onCornerDrag;

  const CropWidget({
    super.key,
    required this.imageFile,
    required this.imageSize,
    required this.cropRect,
    this.isHCentered = false,
    this.isVCentered = false,
    required this.onPanUpdate,
    required this.onCornerDrag,
  });

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      minScale: 0.5,
      maxScale: 4.0,
      child: Center(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final imageAspect = imageSize.width / imageSize.height;
            final containerAspect = constraints.maxWidth / constraints.maxHeight;
            
            late double displayWidth, displayHeight, offsetX, offsetY;
            
            if (imageAspect > containerAspect) {
              displayWidth = constraints.maxWidth;
              displayHeight = constraints.maxWidth / imageAspect;
              offsetX = 0;
              offsetY = (constraints.maxHeight - displayHeight) / 2;
            } else {
              displayHeight = constraints.maxHeight;
              displayWidth = constraints.maxHeight * imageAspect;
              offsetY = 0;
              offsetX = (constraints.maxWidth - displayWidth) / 2;
            }
            
            final displaySize = Size(displayWidth, displayHeight);
            final displayOffset = Offset(offsetX, offsetY);
            final scale = displayWidth / imageSize.width;
            
            return Stack(
              children: [
                Positioned(
                  left: offsetX,
                  top: offsetY,
                  width: displayWidth,
                  height: displayHeight,
                  child: Image.file(imageFile, fit: BoxFit.contain, filterQuality: FilterQuality.high),
                ),
                Positioned(
                  left: offsetX,
                  top: offsetY,
                  width: displayWidth,
                  height: displayHeight,
                  child: GestureDetector(
                    onPanUpdate: (details) {
                      final localPos = details.localPosition;
                      final cropDisplayRect = Rect.fromLTWH(
                        cropRect.left * scale,
                        cropRect.top * scale,
                        cropRect.width * scale,
                        cropRect.height * scale,
                      );
                      
                      if (cropDisplayRect.contains(localPos)) {
                        onPanUpdate(details, displaySize, displayOffset);
                      }
                    },
                    child: CustomPaint(
                      painter: CropPainter(
                        imageSize: imageSize,
                        cropRect: cropRect,
                        displaySize: displaySize,
                        isHCentered: isHCentered,
                        isVCentered: isVCentered,
                      ),
                    ),
                  ),
                ),
                ..._buildCornerHandles(scale, displaySize, displayOffset),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _buildCornerHandles(double scale, Size displaySize, Offset displayOffset) {
    final corners = [
      Alignment.topLeft,
      Alignment.topRight,
      Alignment.bottomLeft,
      Alignment.bottomRight,
    ];

    return corners.map((alignment) {
      double left = displayOffset.dx;
      double top = displayOffset.dy;
      
      if (alignment.x < 0) {
        left += cropRect.left * scale;
      } else {
        left += cropRect.right * scale;
      }
      
      if (alignment.y < 0) {
        top += cropRect.top * scale;
      } else {
        top += cropRect.bottom * scale;
      }
      
      return Positioned(
        left: left - 10,
        top: top - 10,
        child: GestureDetector(
          onPanUpdate: (details) => onCornerDrag(details, alignment, displaySize),
          child: Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: Colors.blue, width: 3),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
          ),
        ),
      );
    }).toList();
  }
}
