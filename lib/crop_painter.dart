import 'package:flutter/material.dart';

class CropPainter extends CustomPainter {
  final Size imageSize;
  final Rect cropRect;
  final Size displaySize;
  final bool isHCentered;
  final bool isVCentered;

  CropPainter({
    required this.imageSize,
    required this.cropRect,
    required this.displaySize,
    this.isHCentered = false,
    this.isVCentered = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final scale = displaySize.width / imageSize.width;

    final cropDisplayRect = Rect.fromLTWH(
      cropRect.left * scale,
      cropRect.top * scale,
      cropRect.width * scale,
      cropRect.height * scale,
    );

    // 使用 Path 创建遮罩 - 整个画布减去裁剪框区域
    final maskPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
      ..addRect(cropDisplayRect)
      ..fillType = PathFillType.evenOdd;

    final maskPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.5)
      ..style = PaintingStyle.fill;

    canvas.drawPath(maskPath, maskPaint);

    // ── 居中对齐辅助线（虚线） ──
    final centerLinePaint =
        Paint()
          ..color = Colors.yellowAccent.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0;

    if (isHCentered) {
      final cx = displaySize.width / 2;
      _drawDashedLine(
        canvas,
        Offset(cx, 0),
        Offset(cx, displaySize.height),
        centerLinePaint,
      );
    }
    if (isVCentered) {
      final cy = displaySize.height / 2;
      _drawDashedLine(
        canvas,
        Offset(0, cy),
        Offset(displaySize.width, cy),
        centerLinePaint,
      );
    }

    // 绘制裁剪框边框
    final borderPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    canvas.drawRect(cropDisplayRect, borderPaint);

    // 绘制九宫格辅助线
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    for (int i = 1; i < 3; i++) {
      final x = cropDisplayRect.left + (cropDisplayRect.width * i / 3);
      canvas.drawLine(
        Offset(x, cropDisplayRect.top),
        Offset(x, cropDisplayRect.bottom),
        gridPaint,
      );
    }

    for (int i = 1; i < 3; i++) {
      final y = cropDisplayRect.top + (cropDisplayRect.height * i / 3);
      canvas.drawLine(
        Offset(cropDisplayRect.left, y),
        Offset(cropDisplayRect.right, y),
        gridPaint,
      );
    }

    // ── 裁剪分辨率标签 ──
    _drawResolutionLabel(canvas, cropDisplayRect);
  }

  /// 绘制虚线（仅支持水平或垂直方向）
  void _drawDashedLine(Canvas canvas, Offset start, Offset end, Paint paint) {
    const double dashLen = 6.0;
    const double gapLen = 4.0;

    if ((start.dx - end.dx).abs() < 0.5) {
      // 垂直线
      double y = start.dy;
      while (y < end.dy) {
        final segEnd = (y + dashLen).clamp(start.dy, end.dy);
        canvas.drawLine(Offset(start.dx, y), Offset(start.dx, segEnd), paint);
        y += dashLen + gapLen;
      }
    } else {
      // 水平线
      double x = start.dx;
      while (x < end.dx) {
        final segEnd = (x + dashLen).clamp(start.dx, end.dx);
        canvas.drawLine(Offset(x, start.dy), Offset(segEnd, start.dy), paint);
        x += dashLen + gapLen;
      }
    }
  }

  /// 在裁剪框内绘制分辨率标签
  void _drawResolutionLabel(Canvas canvas, Rect cropDisplayRect) {
    final resWidth = cropRect.width.round();
    final resHeight = cropRect.height.round();
    final resText = '$resWidth × $resHeight';

    final textPainter = TextPainter(
      text: TextSpan(
        text: resText,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    textPainter.layout();

    const double hPad = 8.0;
    const double vPad = 4.0;
    final bgWidth = textPainter.width + hPad * 2;
    final bgHeight = textPainter.height + vPad * 2;

    // 默认放在裁剪框底部居中；如果裁剪框太小则放到上方或下方外侧
    double bgLeft = cropDisplayRect.center.dx - bgWidth / 2;
    double bgTop;
    if (cropDisplayRect.height < bgHeight + 24) {
      bgTop = cropDisplayRect.top - bgHeight - 4;
      if (bgTop < 0) bgTop = cropDisplayRect.bottom + 4;
    } else {
      bgTop = cropDisplayRect.bottom - bgHeight - 8;
    }
    bgLeft = bgLeft.clamp(0.0, displaySize.width - bgWidth);
    bgTop = bgTop.clamp(0.0, displaySize.height - bgHeight);

    final bgRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(bgLeft, bgTop, bgWidth, bgHeight),
      const Radius.circular(4),
    );
    canvas.drawRRect(
      bgRect,
      Paint()..color = Colors.black.withValues(alpha: 0.6),
    );
    textPainter.paint(canvas, Offset(bgLeft + hPad, bgTop + vPad));
  }

  @override
  bool shouldRepaint(CropPainter oldDelegate) {
    return oldDelegate.cropRect != cropRect ||
        oldDelegate.imageSize != imageSize ||
        oldDelegate.displaySize != displaySize ||
        oldDelegate.isHCentered != isHCentered ||
        oldDelegate.isVCentered != isVCentered;
  }
}
