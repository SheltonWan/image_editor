import 'package:flutter/material.dart';
import 'image_crop_screen.dart';

class AspectRatioSelector extends StatelessWidget {
  final CropAspectRatio selectedRatio;
  final Function(CropAspectRatio) onRatioChanged;

  const AspectRatioSelector({
    super.key,
    required this.selectedRatio,
    required this.onRatioChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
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
          _buildRatioButton(
            context,
            '16:9',
            CropAspectRatio.ratio16x9,
            Icons.crop_16_9,
          ),
          _buildRatioButton(
            context,
            '4:3',
            CropAspectRatio.ratio4x3,
            Icons.crop_3_2,
          ),
          _buildRatioButton(
            context,
            '正方形',
            CropAspectRatio.square,
            Icons.crop_square,
          ),
          _buildRatioButton(
            context,
            '自由',
            CropAspectRatio.free,
            Icons.crop_free,
          ),
        ],
      ),
    );
  }

  Widget _buildRatioButton(
    BuildContext context,
    String label,
    CropAspectRatio ratio,
    IconData icon,
  ) {
    final isSelected = selectedRatio == ratio;
    
    return InkWell(
      onTap: () => onRatioChanged(ratio),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? Colors.blue : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: isSelected ? Colors.white : Colors.grey[700],
              size: 24,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : Colors.grey[700],
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
