# 图片裁剪应用使用指南

## 快速开始

1. **安装依赖**
   ```bash
   flutter pub get
   ```

2. **运行应用**
   ```bash
   # iOS 模拟器
   flutter run -d iPhone

   # Android 模拟器  
   flutter run

   # 或查看可用设备后选择
   flutter devices
   flutter run -d <device-id>
   ```

## 主要功能

### 1. 选择图片
- 启动应用后，点击中央的"选择图片"按钮
- 或使用右下角的浮动按钮（相机图标）
- 从相册中选择一张图片进行裁剪

### 2. 裁剪比例选择
在顶部工具栏中选择你需要的裁剪比例：

| 图标 | 名称 | 比例 | 适用场景 |
|------|------|------|---------|
| 📐 | 16:9 | 16:9 | 宽屏视频、横幅 |
| 📐 | 4:3 | 4:3 | 传统照片、演示 |
| ⬜ | 正方形 | 1:1 | 社交媒体头像、Instagram |
| 🔲 | 自由 | 任意 | 不限制比例 |

### 3. 调整裁剪区域

#### 移动裁剪框
- 在**裁剪框内部**按住并拖拽
- 裁剪框会随着手指移动
- 自动限制在图片边界内

#### 调整裁剪框大小
- 裁剪框四个角有**白色圆形控制点**
- 拖拽任意控制点可调整大小
- 固定比例模式下会保持选定的比例
- 自由模式下可任意调整

#### 缩放查看
- 使用**双指缩放**手势放大图片
- 便于精确调整裁剪区域
- 支持 0.5x 到 4x 缩放

### 4. 视觉辅助

- **半透明遮罩**：裁剪框外的区域显示为半透明黑色
- **九宫格辅助线**：帮助构图对齐
- **白色边框**：清晰标识裁剪区域
- **蓝色控制点**：四个角的拖拽手柄

### 5. 保存图片
- 调整完成后，点击**右上角的保存图标**
- 图片会保存到应用文档目录
- 显示保存路径的提示消息
- 点击"查看"按钮可预览裁剪结果

## 技术实现

### 核心组件

1. **ImageCropScreen** - 主页面
   - 图片选择
   - 状态管理
   - 裁剪逻辑

2. **CropWidget** - 裁剪组件
   - 图片显示
   - 手势处理
   - 控制点渲染

3. **CropPainter** - 自定义绘制
   - 遮罩层
   - 裁剪框边框
   - 九宫格辅助线

4. **AspectRatioSelector** - 比例选择器
   - 比例切换
   - UI 反馈

### 使用的 Flutter 包

```yaml
dependencies:
  image_picker: ^1.0.7     # 图片选择
  image: ^4.1.7            # 图片处理和裁剪
  path_provider: ^2.1.2    # 文件路径
  permission_handler: ^11.2.0  # 权限管理
```

## 权限配置

### iOS (ios/Runner/Info.plist)
```xml
<key>NSPhotoLibraryUsageDescription</key>
<string>需要访问您的相册以选择图片进行裁剪</string>
<key>NSCameraUsageDescription</key>
<string>需要访问您的相机以拍照</string>
```

### Android (android/app/src/main/AndroidManifest.xml)
```xml
<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE"/>
<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE"/>
<uses-permission android:name="android.permission.CAMERA"/>
```

## 常见问题

### Q: 如何找到保存的图片？
A: 裁剪后的图片保存在应用的文档目录中，路径会显示在保存成功的提示消息中。点击"查看"按钮可直接预览。

### Q: 为什么无法选择图片？
A: 请确保已授予应用相册访问权限。在设置中检查应用权限。

### Q: 如何取消当前裁剪？
A: 点击左上角返回按钮可重新选择图片。

### Q: 支持哪些图片格式？
A: 支持常见的 JPEG、PNG 等格式，裁剪后统一保存为 JPEG 格式。

## 项目结构

```
imagecrop/
├── lib/
│   ├── main.dart                  # 应用入口
│   ├── image_crop_screen.dart     # 主裁剪页面
│   ├── crop_painter.dart          # 裁剪框绘制器
│   └── aspect_ratio_selector.dart # 比例选择器
├── ios/
│   └── Runner/
│       └── Info.plist            # iOS 权限配置
├── android/
│   └── app/
│       └── src/main/
│           └── AndroidManifest.xml  # Android 权限配置
└── pubspec.yaml                  # 依赖配置
```

## 开发建议

### 自定义裁剪比例
在 `image_crop_screen.dart` 中添加新的比例：

```dart
enum CropAspectRatio {
  ratio16x9,
  ratio4x3,
  square,
  ratio21x9,  // 新增 21:9
  free,
}
```

然后在 `_getAspectRatio()` 方法和选择器中添加对应逻辑。

### 修改保存格式
在 `_saveCroppedImage()` 方法中：

```dart
// JPEG (当前)
await file.writeAsBytes(img.encodeJpg(croppedImage));

// PNG
await file.writeAsBytes(img.encodePng(croppedImage));
```

### 调整裁剪框样式
在 `crop_painter.dart` 中修改：

```dart
// 边框颜色和宽度
final borderPaint = Paint()
  ..color = Colors.blue  // 改变颜色
  ..strokeWidth = 3;     // 改变宽度

// 遮罩透明度
..color = Colors.black.withValues(alpha: 0.7)  // 增加遮罩深度
```

## 性能优化建议

1. 对于大图片，考虑先进行压缩
2. 使用 `compute` 函数在后台线程处理图片
3. 添加缓存机制避免重复加载

## 许可证

MIT License - 可自由使用和修改
