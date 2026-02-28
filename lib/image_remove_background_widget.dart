import 'dart:io';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb, compute;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

bool get _isDesktop =>
    !kIsWeb &&
    (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

/// 抠图方案枚举
enum RemoveBgMethod {
  local,  // 本地免费（边缘洪水填充）
  api,    // remove.bg API（付费）
}

// ────────────────────────────────────────────────────
// 本地洪水填充抠图 — 在 isolate 里执行，避免卡 UI
// ────────────────────────────────────────────────────

class _LocalRemoveParams {
  final Uint8List imageBytes;
  final int tolerance;
  final int featherRadius;
  final bool forceSquare;
  _LocalRemoveParams(
    this.imageBytes,
    this.tolerance,
    this.featherRadius,
    this.forceSquare,
  );
}

// ── 辅助：取列表中位数 ──
int _median(List<int> list) {
  list.sort();
  final n = list.length;
  if (n == 0) return 0;
  return n.isOdd ? list[n ~/ 2] : ((list[n ~/ 2 - 1] + list[n ~/ 2]) ~/ 2);
}

// ── 辅助：高斯平滑函数 ──
double _gaussian(double x, double sigma) {
  return math.exp(-(x * x) / (2 * sigma * sigma));
}

/// 在独立 isolate 中执行本地抠图（增强版）
Future<Uint8List> _localRemoveBackground(_LocalRemoveParams params) async {
  final image = img.decodeImage(params.imageBytes);
  if (image == null) throw Exception('图片解码失败');

  final w = image.width;
  final h = image.height;
  final tolerance = params.tolerance;

  // ═══════════════════════════════════════════════════
  // 1. 精确背景采样：四条边每隔 max(1, dim/40) 像素采样，取中位数
  // ═══════════════════════════════════════════════════
  final samplesR = <int>[];
  final samplesG = <int>[];
  final samplesB = <int>[];

  final stepX = math.max(1, w ~/ 40);
  final stepY = math.max(1, h ~/ 40);
  // 上下边
  for (int x = 0; x < w; x += stepX) {
    for (final y in [0, h - 1]) {
      final p = image.getPixel(x, y);
      samplesR.add(p.r.toInt());
      samplesG.add(p.g.toInt());
      samplesB.add(p.b.toInt());
    }
  }
  // 左右边（去掉角点重复）
  for (int y = stepY; y < h - 1; y += stepY) {
    for (final x in [0, w - 1]) {
      final p = image.getPixel(x, y);
      samplesR.add(p.r.toInt());
      samplesG.add(p.g.toInt());
      samplesB.add(p.b.toInt());
    }
  }
  final bgR = _median(samplesR);
  final bgG = _median(samplesG);
  final bgB = _median(samplesB);

  double colorDist(img.Pixel p) {
    final dr = p.r.toInt() - bgR;
    final dg = p.g.toInt() - bgG;
    final db = p.b.toInt() - bgB;
    return math.sqrt(dr * dr + dg * dg + db * db);
  }

  bool isBgColor(img.Pixel p) => colorDist(p) <= tolerance;

  // ═══════════════════════════════════════════════════
  // 2. BFS 洪水填充：从四条边缘向内扩展标记背景
  // ═══════════════════════════════════════════════════
  final visited = List<bool>.filled(w * h, false);
  final queue = Queue<int>();

  void enqueue(int x, int y) {
    final idx = y * w + x;
    if (!visited[idx] && isBgColor(image.getPixel(x, y))) {
      visited[idx] = true;
      queue.add(idx);
    }
  }

  for (int x = 0; x < w; x++) {
    enqueue(x, 0);
    enqueue(x, h - 1);
  }
  for (int y = 1; y < h - 1; y++) {
    enqueue(0, y);
    enqueue(w - 1, y);
  }
  while (queue.isNotEmpty) {
    final idx = queue.removeFirst();
    final x = idx % w;
    final y = idx ~/ w;
    if (x > 0) enqueue(x - 1, y);
    if (x < w - 1) enqueue(x + 1, y);
    if (y > 0) enqueue(x, y - 1);
    if (y < h - 1) enqueue(x, y + 1);
  }

  // ═══════════════════════════════════════════════════
  // 3. 形态学腐蚀：背景 mask 向前景扩展 1px 消除残留色边
  // ═══════════════════════════════════════════════════
  final eroded = List<bool>.from(visited);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final idx = y * w + x;
      if (!visited[idx]) {
        // 如果四邻中有背景像素，也标为背景
        bool touchBg = false;
        if (x > 0 && visited[idx - 1]) touchBg = true;
        if (x < w - 1 && visited[idx + 1]) touchBg = true;
        if (y > 0 && visited[idx - w]) touchBg = true;
        if (y < h - 1 && visited[idx + w]) touchBg = true;
        // 额外检查：这个前景像素的颜色是否接近背景（在容差 ×1.3 内）
        if (touchBg && colorDist(image.getPixel(x, y)) <= tolerance * 1.3) {
          eroded[idx] = true;
        }
      }
    }
  }

  // ═══════════════════════════════════════════════════
  // 4. 距离场 + 高斯羽化
  // ═══════════════════════════════════════════════════
  final feather = params.featherRadius;
  final effectiveFeather = feather + 2; // 额外 2px 用于高斯过渡
  final distMap = List<int>.filled(w * h, effectiveFeather + 1);

  // BFS 计算前景像素到背景边界的距离
  {
    final bfsQ = Queue<int>();
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final idx = y * w + x;
        if (eroded[idx]) {
          distMap[idx] = 0;
        } else {
          bool nearBg = false;
          if (x > 0 && eroded[idx - 1]) nearBg = true;
          if (x < w - 1 && eroded[idx + 1]) nearBg = true;
          if (y > 0 && eroded[idx - w]) nearBg = true;
          if (y < h - 1 && eroded[idx + w]) nearBg = true;
          if (nearBg) {
            distMap[idx] = 1;
            bfsQ.add(idx);
          }
        }
      }
    }
    while (bfsQ.isNotEmpty) {
      final idx = bfsQ.removeFirst();
      final d = distMap[idx];
      if (d >= effectiveFeather) continue;
      final x = idx % w;
      final y = idx ~/ w;
      for (final nIdx in [
        if (x > 0) idx - 1,
        if (x < w - 1) idx + 1,
        if (y > 0) idx - w,
        if (y < h - 1) idx + w,
      ]) {
        if (distMap[nIdx] > d + 1 && !eroded[nIdx]) {
          distMap[nIdx] = d + 1;
          bfsQ.add(nIdx);
        }
      }
    }
  }

  // ═══════════════════════════════════════════════════
  // 5. 颜色去污：边缘像素用最近纯前景像素颜色替换 RGB
  //    避免前景边缘残留背景色晕
  // ═══════════════════════════════════════════════════
  // 预计算：每个边缘像素最近深前景像素的 index
  final decontamR = List<int>.filled(w * h, 0);
  final decontamG = List<int>.filled(w * h, 0);
  final decontamB = List<int>.filled(w * h, 0);
  {
    // 第一遍：填充所有非背景像素的原始颜色
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final idx = y * w + x;
        final p = image.getPixel(x, y);
        decontamR[idx] = p.r.toInt();
        decontamG[idx] = p.g.toInt();
        decontamB[idx] = p.b.toInt();
      }
    }
    // 第二遍：对距离 <= effectiveFeather 的边缘前景像素，
    //         搜索 5×5 邻域找距离最大的前景像素颜色来替换
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final idx = y * w + x;
        if (!eroded[idx] && distMap[idx] <= effectiveFeather) {
          int bestDist = 0;
          int bestR = decontamR[idx];
          int bestG = decontamG[idx];
          int bestB = decontamB[idx];
          for (int dy = -3; dy <= 3; dy++) {
            for (int dx = -3; dx <= 3; dx++) {
              final nx = x + dx;
              final ny = y + dy;
              if (nx < 0 || nx >= w || ny < 0 || ny >= h) continue;
              final nIdx = ny * w + nx;
              if (!eroded[nIdx] && distMap[nIdx] > bestDist) {
                bestDist = distMap[nIdx];
                final np = image.getPixel(nx, ny);
                bestR = np.r.toInt();
                bestG = np.g.toInt();
                bestB = np.b.toInt();
              }
            }
          }
          decontamR[idx] = bestR;
          decontamG[idx] = bestG;
          decontamB[idx] = bestB;
        }
      }
    }
  }

  // ═══════════════════════════════════════════════════
  // 6. 合成最终图像：背景透明，边缘高斯渐变 alpha + 去污颜色
  // ═══════════════════════════════════════════════════
  final sigma = effectiveFeather / 2.5; // 高斯 sigma
  final result = img.Image(width: w, height: h, numChannels: 4);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final idx = y * w + x;
      final src = image.getPixel(x, y);
      final dst = result.getPixel(x, y);
      if (eroded[idx]) {
        dst.setRgba(0, 0, 0, 0);
      } else if (distMap[idx] <= effectiveFeather) {
        // 高斯平滑 alpha 过渡
        final t = distMap[idx].toDouble();
        final alphaFactor = _gaussian(effectiveFeather - t, sigma);
        final rawAlpha = ((1.0 - alphaFactor) * src.a.toInt()).round().clamp(
          0,
          255,
        );
        dst.setRgba(decontamR[idx], decontamG[idx], decontamB[idx], rawAlpha);
      } else {
        dst.setRgba(src.r.toInt(), src.g.toInt(), src.b.toInt(), src.a.toInt());
      }
    }
  }

  // 裁掉纯透明边缘
  final trimmed = img.trim(result, mode: img.TrimMode.transparent);

  // 正方形输出
  img.Image finalImage;
  if (params.forceSquare) {
    final size = math.max(trimmed.width, trimmed.height);
    finalImage = img.Image(width: size, height: size, numChannels: 4);
    final dstX = (size - trimmed.width) ~/ 2;
    final dstY = (size - trimmed.height) ~/ 2;
    img.compositeImage(finalImage, trimmed, dstX: dstX, dstY: dstY);
  } else {
    finalImage = trimmed;
  }

  return Uint8List.fromList(img.encodePng(finalImage));
}

// ────────────────────────────────────────────────────
// Widget
// ────────────────────────────────────────────────────

class ImageRemoveBackgroundWidget extends StatefulWidget {
  final File imageFile;
  final Size imageSize;

  const ImageRemoveBackgroundWidget({
    super.key,
    required this.imageFile,
    required this.imageSize,
  });

  @override
  State<ImageRemoveBackgroundWidget> createState() => _ImageRemoveBackgroundWidgetState();
}

class _ImageRemoveBackgroundWidgetState extends State<ImageRemoveBackgroundWidget> {
  static const String _apiKeyPrefsKey = 'removebg_api_key';
  static const String _removeBgApiUrl = 'https://api.remove.bg/v1.0/removebg';

  // 通用
  bool _isProcessing = false;
  File? _processedImageFile;
  bool _forceSquare = true;
  RemoveBgMethod _method = RemoveBgMethod.local;

  // 本地方案参数
  double _tolerance = 30;
  double _featherRadius = 3;

  // API 方案参数
  bool _isApiKeyLoading = true;
  bool _obscureApiKey = true;
  final TextEditingController _apiKeyController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadApiKey();
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    super.dispose();
  }

  Future<void> _loadApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getString(_apiKeyPrefsKey) ?? '';
    if (!mounted) return;
    setState(() {
      _apiKeyController.text = key;
      _isApiKeyLoading = false;
    });
  }

  Future<void> _saveApiKey() async {
    final key = _apiKeyController.text.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_apiKeyPrefsKey, key);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('API Key 已保存')),
    );
  }

  // ── 处理入口 ──

  Future<void> _processImage() async {
    if (_method == RemoveBgMethod.api) {
      await _processWithApi();
    } else {
      await _processLocal();
    }
  }

  // ── 本地免费抠图 ──

  Future<void> _processLocal() async {
    setState(() => _isProcessing = true);
    try {
      final bytes = await widget.imageFile.readAsBytes();
      final resultBytes = await compute(
        _localRemoveBackground,
        _LocalRemoveParams(
          bytes,
          _tolerance.toInt(),
          _featherRadius.toInt(),
          _forceSquare,
        ),
      );

      final tempDir = await getTemporaryDirectory();
      final tempFile = File(
        '${tempDir.path}/nobg_local_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await tempFile.writeAsBytes(resultBytes);

      if (!mounted) return;
      setState(() => _processedImageFile = tempFile);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('本地抠图失败: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ── remove.bg API 抠图 ──

  Future<void> _processWithApi() async {
    final apiKey = _apiKeyController.text.trim();
    if (apiKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先填写并保存 remove.bg API Key')),
      );
      return;
    }

    setState(() => _isProcessing = true);
    try {
      final request = http.MultipartRequest('POST', Uri.parse(_removeBgApiUrl))
        ..headers['X-Api-Key'] = apiKey
        ..fields['size'] = 'auto'
        ..files.add(
          await http.MultipartFile.fromPath('image_file', widget.imageFile.path),
        );

      final response = await request.send();
      final responseBytes = await response.stream.toBytes();

      if (response.statusCode != 200) {
        final errorMessage = _extractErrorMessage(responseBytes);
        throw Exception('抠图失败(${response.statusCode}): $errorMessage');
      }

      img.Image? resultImage = img.decodeImage(responseBytes);
      if (resultImage == null) throw Exception('抠图结果解析失败');

      if (_forceSquare) {
        resultImage = _toSquareImage(resultImage);
      }

      final tempDir = await getTemporaryDirectory();
      final tempFile = File(
        '${tempDir.path}/nobg_api_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await tempFile.writeAsBytes(img.encodePng(resultImage));

      if (!mounted) return;
      setState(() => _processedImageFile = tempFile);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('处理失败: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ── 工具方法 ──

  String _extractErrorMessage(Uint8List bytes) {
    try {
      final dynamic decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map<String, dynamic> && decoded['errors'] is List) {
        final errors = decoded['errors'] as List;
        if (errors.isNotEmpty && errors.first is Map<String, dynamic>) {
          final first = errors.first as Map<String, dynamic>;
          final title = first['title']?.toString();
          if (title != null && title.isNotEmpty) return title;
        }
      }
      return utf8.decode(bytes);
    } catch (_) {
      return '未知错误';
    }
  }

  img.Image _toSquareImage(img.Image source) {
    final size = math.max(source.width, source.height);
    final squareImage = img.Image(width: size, height: size, numChannels: 4);
    final dstX = (size - source.width) ~/ 2;
    final dstY = (size - source.height) ~/ 2;
    img.compositeImage(squareImage, source, dstX: dstX, dstY: dstY);
    return squareImage;
  }

  Future<void> _saveImage() async {
    if (_processedImageFile == null) return;
    try {
      if (_isDesktop) {
        final savePath = await FilePicker.platform.saveFile(
          dialogTitle: '保存去背景后的图片',
          fileName: 'nobg_${DateTime.now().millisecondsSinceEpoch}.png',
          type: FileType.custom,
          allowedExtensions: ['png'],
        );
        if (savePath != null) {
          var finalPath = savePath;
          if (!finalPath.toLowerCase().endsWith('.png')) {
            finalPath = '$finalPath.png';
          }
          await _processedImageFile!.copy(finalPath);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('图片已保存至: $finalPath')),
            );
          }
        }
      } else {
        final directory = await getApplicationDocumentsDirectory();
        final filePath =
            '${directory.path}/nobg_${DateTime.now().millisecondsSinceEpoch}.png';
        await _processedImageFile!.copy(filePath);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('图片已保存至: $filePath')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败: $e')),
        );
      }
    }
  }

  // ── UI ──

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // 图片预览区
        Expanded(
          child: Container(
            color: Colors.black12,
            child: Center(
              child: _isProcessing
                  ? const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 16),
                        Text('正在处理图片...'),
                      ],
                    )
                  : _processedImageFile != null
                      ? Image.file(_processedImageFile!)
                      : Image.file(widget.imageFile),
            ),
          ),
        ),

        // 底部控制面板
        Container(
          padding: const EdgeInsets.all(12),
          color: Colors.grey[100],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [

              // ① 方案切换
              Row(
                children: [
                  const Text('方案：', style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('本地免费'),
                    selected: _method == RemoveBgMethod.local,
                    selectedColor: Colors.orange[100],
                    onSelected: (_) => setState(() => _method = RemoveBgMethod.local),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('remove.bg API'),
                    selected: _method == RemoveBgMethod.api,
                    selectedColor: Colors.blue[100],
                    onSelected: (_) => setState(() => _method = RemoveBgMethod.api),
                  ),
                  const SizedBox(width: 16),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        value: _forceSquare,
                        onChanged: (v) => setState(() => _forceSquare = v ?? true),
                      ),
                      const Text('正方形'),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 8),

              // ② 方案专属参数
              if (_method == RemoveBgMethod.local) _buildLocalOptions(),
              if (_method == RemoveBgMethod.api) _buildApiOptions(),

              const SizedBox(height: 12),

              // ③ 操作按钮
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  ElevatedButton.icon(
                    onPressed: _isProcessing ? null : _processImage,
                    icon: const Icon(Icons.auto_fix_high),
                    label: Text(
                      _method == RemoveBgMethod.local ? '本地抠图' : 'API 抠图',
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor:
                          _method == RemoveBgMethod.local ? Colors.orange : Colors.blue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                    ),
                  ),
                  if (_processedImageFile != null)
                    ElevatedButton.icon(
                      onPressed: _isProcessing ? null : _saveImage,
                      icon: const Icon(Icons.save),
                      label: const Text('保存结果'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 本地方案参数面板
  Widget _buildLocalOptions() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('颜色容差：'),
            Expanded(
              child: Slider(
                value: _tolerance,
                min: 5,
                max: 120,
                divisions: 23,
                label: _tolerance.toInt().toString(),
                onChanged: (v) => setState(() => _tolerance = v),
              ),
            ),
            SizedBox(
              width: 36,
              child: Text('${_tolerance.toInt()}', textAlign: TextAlign.center),
            ),
          ],
        ),
        Row(
          children: [
            const Text('边缘羽化：'),
            Expanded(
              child: Slider(
                value: _featherRadius,
                min: 0,
                max: 10,
                divisions: 10,
                label: _featherRadius.toInt().toString(),
                onChanged: (v) => setState(() => _featherRadius = v),
              ),
            ),
            SizedBox(
              width: 36,
              child: Text(
                '${_featherRadius.toInt()}px',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
        const Text(
          '说明：从图片四条边向内做洪水填充，把与边缘颜色相近的连续区域变为透明。'
          '「边缘羽化」可柔化前景边缘锯齿（0=硬切，值越大过渡越平滑）。',
          style: TextStyle(fontSize: 11, color: Colors.black54),
        ),
      ],
    );
  }

  /// API 方案参数面板
  Widget _buildApiOptions() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _apiKeyController,
                obscureText: _obscureApiKey,
                enabled: !_isProcessing && !_isApiKeyLoading,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: 'remove.bg API Key',
                  hintText: '输入你的 API Key',
                  suffixIcon: IconButton(
                    onPressed: () => setState(() => _obscureApiKey = !_obscureApiKey),
                    icon: Icon(_obscureApiKey ? Icons.visibility : Icons.visibility_off),
                  ),
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: _isProcessing || _isApiKeyLoading ? null : _saveApiKey,
              child: const Text('保存'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          '说明：使用 remove.bg AI 进行真实主体分割，效果最好，需付费 API Key。',
          style: TextStyle(fontSize: 11, color: Colors.black54),
        ),
      ],
    );
  }
}
