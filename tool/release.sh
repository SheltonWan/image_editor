#!/bin/bash

# 一键发布脚本
# 支持构建 iOS、Android、macOS 发布包，并上传到蒲公英平台

set -e

# ==================== 配置区 ====================
# 蒲公英配置
PGYER_API_KEY="1802a8baeee0e950a4166f7aff431312"  # 请在这里填入您的蒲公英 API Key

# iOS 签名配置(自动管理签名时只需配置导出方式)
IOS_EXPORT_METHOD="release-testing"  # 导出方式: development(开发测试), release-testing(AdHoc分发), app-store(App Store发布)
IOS_TEAM_ID="9AS76X65QC"  # Apple Team ID (可在 https://developer.apple.com/account 查看,格式如: "A1B2C3D4E5")
IOS_BUNDLE_ID="com.ephnic.sango"  # App Bundle ID

# macOS 签名配置
MACOS_CODESIGN_IDENTITY="3rd Party Mac Developer Installer: Ephnic Co., Ltd. (9AS76X65QC)"  # 代码签名身份,留空则不签名(如: "Developer ID Application: Your Name (TEAM_ID)")

# ==================== 函数定义 ====================

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# 检查必要的工具
check_dependencies() {
    log_info "检查依赖工具..."

    if ! command -v fvm &> /dev/null && ! command -v flutter &> /dev/null; then
        log_error "Flutter 未安装或不在 PATH 中"
        exit 1
    fi

    # 设置 Flutter 命令
    if command -v fvm &> /dev/null; then
        FLUTTER_CMD="fvm flutter"
    else
        FLUTTER_CMD="flutter"
    fi

    log_info "使用 Flutter: $FLUTTER_CMD"
}

# 获取版本信息
get_version_info() {
    VERSION_NUMBER=$(grep "^version:" pubspec.yaml | awk '{debugPrint $2}' | cut -d'+' -f1)
    BUILD_NUMBER=$(grep "^version:" pubspec.yaml | awk '{debugPrint $2}' | cut -d'+' -f2)

    if [ -z "$BUILD_NUMBER" ]; then
        BUILD_NUMBER="1"
    fi

    log_info "版本号: $VERSION_NUMBER"
    log_info "构建号: $BUILD_NUMBER"
}

# 更新版本号
increment_version() {
    log_info "更新版本号..."

    local current_version=$(grep "^version:" pubspec.yaml | awk '{debugPrint $2}')
    local version_name=$(echo "$current_version" | cut -d'+' -f1)
    local build_num=$(echo "$current_version" | cut -d'+' -f2)

    # 如果没有构建号,默认为1
    if [ -z "$build_num" ]; then
        build_num="1"
    fi

    # 构建号+1
    local new_build_num=$((build_num + 1))
    local new_version="${version_name}+${new_build_num}"

    # 更新 pubspec.yaml
    if [[ "$OSTYPE" == "darwin"* ]]; then
        # macOS
        sed -i '' "s/^version: .*/version: ${new_version}/" pubspec.yaml
    else
        # Linux
        sed -i "s/^version: .*/version: ${new_version}/" pubspec.yaml
    fi

    log_info "版本号已更新: $current_version -> $new_version"
}

# 清理构建
clean_build() {
    log_info "清理构建缓存..."
    $FLUTTER_CMD clean
    $FLUTTER_CMD pub get
}

# 构建 iOS
build_ios() {
    log_info "开始构建 iOS..."

    # 检查是否在 macOS 上
    if [ "$(uname)" != "Darwin" ]; then
        log_warn "iOS 构建仅支持 macOS 平台，跳过"
        return 1
    fi

    # 构建参数
    local build_args="--release"
    if [ -n "$VERSION_NUMBER" ]; then
        build_args="$build_args --build-name=$VERSION_NUMBER"
    fi
    if [ -n "$BUILD_NUMBER" ]; then
        build_args="$build_args --build-number=$BUILD_NUMBER"
    fi

    # 构建 iOS
    log_info "构建 Flutter iOS 产物..."
    if ! $FLUTTER_CMD build ios $build_args --no-codesign > /tmp/flutter_ios_build.log 2>&1; then
        log_error "Flutter iOS 构建失败,错误信息:"
        tail -30 /tmp/flutter_ios_build.log
        return 1
    fi
    log_info "Flutter iOS 构建成功"

    # 使用 Xcode 构建和导出(使用自动签名)
    log_info "使用 Xcode 构建和导出 IPA..."

    cd ios

    # 清理
    log_info "清理 Xcode 构建缓存..."
    xcodebuild clean -workspace Runner.xcworkspace -scheme Runner -configuration Release > /dev/null 2>&1

    # 构建归档
    log_info "正在构建归档,请稍候..."
    if xcodebuild archive \
        -workspace Runner.xcworkspace \
        -scheme Runner \
        -configuration Release \
        -archivePath build/Runner.xcarchive \
        -allowProvisioningUpdates \
        > build/archive.log 2>&1; then
        log_info "归档构建成功"
    else
        log_error "归档构建失败,查看日志: ios/build/archive.log"
        cat build/archive.log | tail -20
        cd ..
        return 1
    fi

    # 创建 ExportOptions.plist(自动签名模式)
    cat > build/ExportOptions.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>$IOS_EXPORT_METHOD</string>
    <key>uploadBitcode</key>
    <false/>
    <key>uploadSymbols</key>
    <true/>
    <key>compileBitcode</key>
    <false/>
    <key>signingStyle</key>
    <string>automatic</string>
EOF

    # 如果配置了 Team ID，添加到配置中
    if [ -n "$IOS_TEAM_ID" ]; then
        cat >> build/ExportOptions.plist <<EOF
    <key>teamID</key>
    <string>$IOS_TEAM_ID</string>
EOF
    fi

    cat >> build/ExportOptions.plist <<EOF
</dict>
</plist>
EOF

    # 导出 IPA
    log_info "正在导出 IPA,请稍候..."
    if xcodebuild -exportArchive \
        -archivePath build/Runner.xcarchive \
        -exportPath build/ipa \
        -exportOptionsPlist build/ExportOptions.plist \
        -allowProvisioningUpdates \
        > build/export.log 2>&1; then
        log_info "IPA 导出成功"
    else
        log_error "IPA 导出失败,查看日志: ios/build/export.log"
        cat build/export.log | tail -20
        cd ..
        return 1
    fi

    cd ..

    # 查找实际的 IPA 文件
    IOS_IPA_PATH=$(find "$(pwd)/ios/build/ipa" -name "*.ipa" -type f | head -1)

    if [ -f "$IOS_IPA_PATH" ]; then
        log_info "iOS IPA 构建成功: $IOS_IPA_PATH"
        return 0
    else
        log_error "iOS IPA 构建失败: 未找到 IPA 文件"
        log_info "检查目录内容:"
        ls -la "$(pwd)/ios/build/ipa/" 2>/dev/null || log_warn "ipa 目录不存在"
        return 1
    fi
}

# 构建 Android
build_android() {
    log_info "开始构建 Android..."

    # 构建参数
    local build_args="--release"
    if [ -n "$VERSION_NUMBER" ]; then
        build_args="$build_args --build-name=$VERSION_NUMBER"
    fi
    if [ -n "$BUILD_NUMBER" ]; then
        build_args="$build_args --build-number=$BUILD_NUMBER"
    fi

    # 签名配置已在 android/app/build.gradle.kts 和 android/key.properties 中配置

    # 构建 APK
    log_info "构建 APK..."
    $FLUTTER_CMD build apk $build_args > /dev/null 2>&1

    # 构建 App Bundle
    log_info "构建 App Bundle..."
    $FLUTTER_CMD build appbundle $build_args > /dev/null 2>&1

    ANDROID_APK_PATH="$(pwd)/build/app/outputs/flutter-apk/app-release.apk"
    ANDROID_AAB_PATH="$(pwd)/build/app/outputs/bundle/release/app-release.aab"

    if [ -f "$ANDROID_APK_PATH" ]; then
        log_info "Android APK 构建成功: $ANDROID_APK_PATH"
    else
        log_error "Android APK 构建失败"
        return 1
    fi

    if [ -f "$ANDROID_AAB_PATH" ]; then
        log_info "Android AAB 构建成功: $ANDROID_AAB_PATH"
    fi

    return 0
}

# 构建 macOS
build_macos() {
    log_info "开始构建 macOS..."

    # 检查是否在 macOS 上
    if [ "$(uname)" != "Darwin" ]; then
        log_warn "macOS 构建仅支持 macOS 平台，跳过"
        return 1
    fi

    # 构建参数
    local build_args="--release"
    if [ -n "$VERSION_NUMBER" ]; then
        build_args="$build_args --build-name=$VERSION_NUMBER"
    fi
    if [ -n "$BUILD_NUMBER" ]; then
        build_args="$build_args --build-number=$BUILD_NUMBER"
    fi

    # 构建 macOS
    log_info "构建 macOS 应用..."
    if ! $FLUTTER_CMD build macos $build_args > /tmp/flutter_macos_build.log 2>&1; then
        log_error "Flutter macOS 构建失败,错误信息:"
        tail -30 /tmp/flutter_macos_build.log
        return 1
    fi
    log_info "Flutter macOS 构建命令执行成功"

    # 自动查找 .app 文件
    MACOS_APP_PATH=$(find "$(pwd)/build/macos/Build/Products/Release" -name "*.app" -type d -maxdepth 1 | head -1)

    if [ -n "$MACOS_APP_PATH" ] && [ -d "$MACOS_APP_PATH" ]; then
        log_info "macOS 应用构建成功: $MACOS_APP_PATH"

        # 代码签名(如果配置了签名身份)
        if [ -n "$MACOS_CODESIGN_IDENTITY" ]; then
            log_info "对 macOS 应用进行代码签名..."
            codesign --force --deep --sign "$MACOS_CODESIGN_IDENTITY" "$MACOS_APP_PATH"

            # 验证签名
            if codesign --verify --verbose "$MACOS_APP_PATH"; then
                log_info "代码签名成功"
            else
                log_warn "代码签名验证失败"
            fi
        else
            log_warn "未配置 macOS 签名身份，跳过代码签名"
        fi

        # 创建 DMG
        log_info "创建 macOS DMG..."
        local app_name=$(basename "$MACOS_APP_PATH" .app)
        MACOS_DMG_PATH="$(pwd)/build/macos/${app_name}-${VERSION_NUMBER}.dmg"

        # 删除旧的 DMG
        [ -f "$MACOS_DMG_PATH" ] && rm "$MACOS_DMG_PATH"

        # 创建 DMG
        hdiutil create -volname "Sango" -srcfolder "$MACOS_APP_PATH" -ov -format UDZO "$MACOS_DMG_PATH"

        if [ -f "$MACOS_DMG_PATH" ]; then
            log_info "macOS DMG 创建成功: $MACOS_DMG_PATH"
        fi

        return 0
    else
        log_error "macOS 应用构建失败: .app 文件不存在"
        log_info "预期路径: $MACOS_APP_PATH"
        log_info "检查实际构建产物:"
        ls -la "$(pwd)/build/macos/Build/Products/Release/" 2>/dev/null || log_warn "Release 目录不存在"
        log_info "构建日志最后 30 行:"
        tail -30 /tmp/flutter_macos_build.log
        return 1
    fi
}

# 上传到蒲公英
upload_to_pgyer() {
    local file_path=$1
    local platform=$2

    if [ -z "$PGYER_API_KEY" ]; then
        log_warn "蒲公英 API Key 未设置，跳过上传"
        return 1
    fi

    if [ ! -f "$file_path" ]; then
        log_error "文件不存在: $file_path"
        return 1
    fi

    log_info "上传 $platform 包到蒲公英..."

    local response=$(curl -s -F "file=@$file_path" \
        -F "_api_key=$PGYER_API_KEY" \
        https://www.pgyer.com/apiv2/app/upload)

    echo "$response"

    # 解析响应
    local code=$(echo "$response" | grep -o '"code":[0-9]*' | cut -d':' -f2)

    if [ "$code" = "0" ]; then
        log_info "$platform 包上传成功"

        # 提取下载链接
        local build_key=$(echo "$response" | grep -o '"buildKey":"[^"]*"' | cut -d'"' -f4)
        if [ -n "$build_key" ]; then
            log_info "下载链接: https://www.pgyer.com/$build_key"
        fi

        return 0
    else
        local message=$(echo "$response" | grep -o '"message":"[^"]*"' | cut -d'"' -f4)
        log_error "$platform 包上传失败: $message"
        return 1
    fi
}

# 显示帮助
show_help() {
    cat <<EOF
使用方法: ./tool/release.sh [选项]

选项:
    --ios           仅构建 iOS
    --android       仅构建 Android
    --macos         仅构建 macOS
    --no-upload     不上传到蒲公英
    --clean         构建前清理缓存
    -h, --help      显示帮助信息

如果不指定平台，将构建所有支持的平台。

示例:
    ./tool/release.sh                    # 构建所有平台并上传
    ./tool/release.sh --ios --android    # 仅构建 iOS 和 Android
    ./tool/release.sh --no-upload        # 构建所有平台但不上传
    ./tool/release.sh --clean --ios      # 清理后构建 iOS

配置:
    请在脚本顶部的配置区填写相关配置信息。
EOF
}

# ==================== 主流程 ====================

main() {
    # 解析参数
    BUILD_IOS=false
    BUILD_ANDROID=false
    BUILD_MACOS=false
    UPLOAD=true
    CLEAN=false

    # 如果没有指定平台，则构建所有平台
    if [ $# -eq 0 ]; then
        BUILD_IOS=true
        BUILD_ANDROID=true
        BUILD_MACOS=true
    fi

    while [ $# -gt 0 ]; do
        case $1 in
            --ios)
                BUILD_IOS=true
                ;;
            --android)
                BUILD_ANDROID=true
                ;;
            --macos)
                BUILD_MACOS=true
                ;;
            --no-upload)
                UPLOAD=false
                ;;
            --clean)
                CLEAN=true
                ;;
            -h|--help)
                show_help
                exit 0
                ;;
            *)
                log_error "未知参数: $1"
                show_help
                exit 1
                ;;
        esac
        shift
    done

    log_info "==================== 开始发布流程 ===================="

    # 检查依赖
    check_dependencies

    # 获取版本信息
    get_version_info

    # 清理构建
    if [ "$CLEAN" = true ]; then
        clean_build
    fi

    # 构建各平台
    if [ "$BUILD_IOS" = true ]; then
        if build_ios; then
            if [ "$UPLOAD" = true ] && [ -n "$IOS_IPA_PATH" ]; then
                upload_to_pgyer "$IOS_IPA_PATH" "iOS"
            fi
        fi
    fi

    if [ "$BUILD_ANDROID" = true ]; then
        if build_android; then
            if [ "$UPLOAD" = true ] && [ -n "$ANDROID_APK_PATH" ]; then
                upload_to_pgyer "$ANDROID_APK_PATH" "Android"
            fi
        fi
    fi

    if [ "$BUILD_MACOS" = true ]; then
        build_macos
    fi

    log_info "==================== 发布流程完成 ===================="

    # 输出构建产物
    echo ""
    log_info "构建产物:"
    [ -n "$IOS_IPA_PATH" ] && [ -f "$IOS_IPA_PATH" ] && echo "  iOS IPA:     $IOS_IPA_PATH"
    [ -n "$ANDROID_APK_PATH" ] && [ -f "$ANDROID_APK_PATH" ] && echo "  Android APK: $ANDROID_APK_PATH"
    [ -n "$ANDROID_AAB_PATH" ] && [ -f "$ANDROID_AAB_PATH" ] && echo "  Android AAB: $ANDROID_AAB_PATH"
    [ -n "$MACOS_APP_PATH" ] && [ -d "$MACOS_APP_PATH" ] && echo "  macOS APP:   $MACOS_APP_PATH"
    [ -n "$MACOS_DMG_PATH" ] && [ -f "$MACOS_DMG_PATH" ] && echo "  macOS DMG:   $MACOS_DMG_PATH"

    # 自动更新版本号
    increment_version
}

# 运行主流程
main "$@"
