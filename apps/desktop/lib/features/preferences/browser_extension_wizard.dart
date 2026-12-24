import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/server/browser_bridge.dart';
import '../../core/server/browser_extension_installer.dart';
import '../../macos/theme/mac_theme.dart';

/// 浏览器扩展安装向导：从 OSS 下载对应平台扩展包，再引导在浏览器中安装。
Future<void> showBrowserExtensionWizard(
  BuildContext context,
  BrowserExtensionPlatform platform,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: const Color(0x66000000),
    builder: (_) => _BrowserExtensionWizard(platform: platform),
  );
}

enum _WizardStep {
  intro,
  downloading,
  downloaded,
  folder,
  instructions,
  manual,
  error,
}

class _BrowserExtensionWizard extends StatefulWidget {
  final BrowserExtensionPlatform platform;

  const _BrowserExtensionWizard({required this.platform});

  @override
  State<_BrowserExtensionWizard> createState() =>
      _BrowserExtensionWizardState();
}

class _BrowserExtensionWizardState extends State<_BrowserExtensionWizard> {
  _WizardStep _step = _WizardStep.intro;
  _WizardStep _manualReturn = _WizardStep.intro;
  String? _zipPath;
  String? _exportPath;
  String? _errorDetail;
  bool _preparing = false;
  BrowserExtensionTarget? _target;

  BrowserExtensionPlatform get _platform => widget.platform;
  bool get _isFirefox => _platform == BrowserExtensionPlatform.firefox;

  @override
  void initState() {
    super.initState();
    if (_isFirefox) {
      _target = BrowserExtensionInstaller.firefoxTarget();
    } else {
      _target = BrowserExtensionInstaller.chromiumTarget(
        preferredId: _platform.id,
      );
    }
  }

  Future<void> _startDownload() async {
    setState(() {
      _step = _WizardStep.downloading;
      _zipPath = null;
      _exportPath = null;
      _errorDetail = null;
    });
    try {
      final zipPath = await BrowserBridge.downloadExtensionPackage(
        _platform.packageName,
      );
      if (!mounted) return;
      setState(() {
        _zipPath = zipPath;
        _step = _WizardStep.downloaded;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorDetail = '$e';
        _step = _WizardStep.error;
      });
    }
  }

  Future<void> _pickFolder() async {
    if (_preparing) return;
    final zipPath = _zipPath;
    if (zipPath == null) {
      setState(() => _step = _WizardStep.error);
      return;
    }
    String? parent;
    try {
      parent = await FilePicker.platform.getDirectoryPath(
        dialogTitle: '选择存放扩展文件的文件夹',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorDetail = '无法打开文件夹选择器：$e';
        _step = _WizardStep.error;
      });
      return;
    }
    if (parent == null || !mounted) return;
    setState(() {
      _preparing = true;
      _errorDetail = null;
    });
    try {
      final path = await BrowserBridge.extractExtensionZip(
        zipPath,
        parentDir: parent,
        folderName: _platform.folderName,
      );
      if (!mounted) return;
      setState(() {
        _preparing = false;
        _exportPath = path;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _preparing = false;
        _errorDetail = '保存扩展失败：$e';
        _step = _WizardStep.error;
      });
    }
  }

  void _showInstructions() {
    final path = _exportPath;
    if (path == null) return;
    setState(() => _step = _WizardStep.instructions);
    unawaited(BrowserExtensionInstaller.revealFolder(path));
    final target = _target;
    if (target != null) {
      unawaited(BrowserExtensionInstaller.openInBrowser(target));
    }
  }

  Future<void> _openManual() async {
    _manualReturn = _step;
    var path = _exportPath;
    if (path == null) {
      try {
        var zip = _zipPath;
        zip ??= await BrowserBridge.downloadExtensionPackage(
          _platform.packageName,
        );
        _zipPath = zip;
        path = await BrowserBridge.extractExtensionZip(
          zip,
          folderName: _platform.folderName,
          targetSubdir: _isFirefox
              ? 'browser-extension-firefox'
              : 'browser-extension',
        );
        unawaited(BrowserExtensionInstaller.revealFolder(path));
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _errorDetail = '$e';
          _step = _WizardStep.error;
        });
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _exportPath = path;
      _step = _WizardStep.manual;
    });
  }

  String _primaryLabel() {
    return switch (_step) {
      _WizardStep.intro => '继续',
      _WizardStep.downloading => '继续',
      _WizardStep.downloaded => '继续',
      _WizardStep.folder => '继续',
      _WizardStep.instructions => '完成',
      _WizardStep.manual => '返回',
      _WizardStep.error => '重试',
    };
  }

  VoidCallback? _primaryAction() {
    return switch (_step) {
      _WizardStep.intro => _startDownload,
      _WizardStep.downloading => null,
      _WizardStep.downloaded => () =>
        setState(() => _step = _WizardStep.folder),
      _WizardStep.folder =>
        _exportPath == null || _preparing ? null : _showInstructions,
      _WizardStep.instructions => () => Navigator.of(context).pop(),
      _WizardStep.manual => () => setState(() => _step = _manualReturn),
      _WizardStep.error => _startDownload,
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    final canCancel = _step != _WizardStep.downloading && !_preparing;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth < 740
              ? constraints.maxWidth
              : 740.0;
          final height = constraints.maxHeight < 520
              ? constraints.maxHeight
              : 520.0;
          return Center(
            child: Container(
              width: width,
              height: height,
              decoration: BoxDecoration(
                color: p.panel,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.panelBorder),
                boxShadow: [
                  BoxShadow(
                    color: p.shadow,
                    blurRadius: 36,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  const SizedBox(height: 28),
                  const _WizardBrowserIcons(),
                  const SizedBox(height: 18),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(46, 6, 46, 18),
                      child: Center(child: _buildBody(p)),
                    ),
                  ),
                  Divider(height: 1, color: p.divider),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    child: Row(
                      children: [
                        _WizardButton(
                          label: '取消',
                          onTap: canCancel
                              ? () => Navigator.of(context).pop()
                              : null,
                        ),
                        const SizedBox(width: 10),
                        _WizardButton(
                          label: '手动安装…',
                          onTap: _step == _WizardStep.manual
                              ? null
                              : () => unawaited(_openManual()),
                        ),
                        const Spacer(),
                        _WizardButton(
                          label: _primaryLabel(),
                          primary: true,
                          onTap: _primaryAction(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  String get _introTitle {
    switch (_platform) {
      case BrowserExtensionPlatform.chrome:
        return '由于 Google 的政策，Downie 的扩展已无法通过 Chrome 商店提供，'
            '需要手动安装。此向导将从服务器下载该扩展，并引导您完成安装。';
      case BrowserExtensionPlatform.edge:
        return 'Edge 扩展需要手动安装。此向导将从服务器下载该扩展，'
            '并引导您完成安装。';
      case BrowserExtensionPlatform.firefox:
        return 'Firefox 扩展需要手动载入。此向导将从服务器下载该扩展，'
            '并引导您完成安装。';
    }
  }

  Widget _buildBody(MacPalette p) {
    switch (_step) {
      case _WizardStep.intro:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _introTitle,
              style: MacText.style(
                size: 13.5,
                weight: FontWeight.w600,
                color: p.textPrimary,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '如果您愿意，也可以完全手动完成安装。如需说明，'
              '请点击下方的「手动安装」按钮。',
              style: MacText.style(
                size: 12,
                color: p.textSecondary,
                height: 1.45,
              ),
            ),
          ],
        );
      case _WizardStep.downloading:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Downie 正在下载该扩展，这只需几秒钟。',
              style: MacText.style(
                size: 13.5,
                weight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 36),
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: p.textTertiary,
              ),
            ),
            const SizedBox(height: 20),
          ],
        );
      case _WizardStep.downloaded:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_rounded, size: 44, color: p.success),
            const SizedBox(height: 12),
            Text(
              '该扩展已下载完成。',
              style: MacText.style(
                size: 13.5,
                weight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
          ],
        );
      case _WizardStep.folder:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '现在，Downie 需要将包含扩展文件的文件夹保存到您电脑上的某个位置。'
              '请选择用于存放该文件夹的位置。',
              style: MacText.style(
                size: 12.5,
                color: p.textPrimary,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '该文件夹不能被移动，并且需要一直保留在您的电脑上，'
              '因为您的浏览器会直接从该文件夹中的内容中运行此扩展。',
              style: MacText.style(
                size: 12,
                color: p.textSecondary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                _WizardButton(
                  label: '选择文件夹…',
                  onTap: _preparing ? null : () => unawaited(_pickFolder()),
                ),
                if (_preparing) ...[
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
            if (_exportPath != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: p.hover,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: SelectableText(
                  _exportPath!,
                  style: MacText.style(size: 11.5, color: p.textPrimary),
                ),
              ),
            ],
          ],
        );
      case _WizardStep.instructions:
        return _buildInstructions(p);
      case _WizardStep.manual:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '手动安装',
              style: MacText.style(
                size: 13.5,
                weight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
            ..._manualSteps(p),
            if (_exportPath != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: p.hover,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: SelectableText(
                  _exportPath!,
                  style: MacText.style(size: 11.5, color: p.textPrimary),
                ),
              ),
            ],
          ],
        );
      case _WizardStep.error:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '请重新尝试安装。如果问题仍然存在，请尝试手动安装该扩展。',
              style: MacText.style(
                size: 13.5,
                weight: FontWeight.w600,
                color: p.textPrimary,
                height: 1.5,
              ),
            ),
            if (_errorDetail != null && _errorDetail!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              SelectableText(
                _errorDetail!,
                style: MacText.style(
                  size: 11.5,
                  color: p.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
          ],
        );
    }
  }

  List<Widget> _manualSteps(MacPalette p) {
    final style = MacText.style(
      size: 12.5,
      color: p.textPrimary,
      height: 1.55,
    );
    if (_isFirefox) {
      return [
        Text(
          '1. 打开 Firefox，在地址栏输入 about:debugging#/runtime/this-firefox。\n'
          '2. 点击「临时载入附加组件」。\n'
          '3. 选择扩展文件夹里的 manifest.json。\n'
          '临时扩展在重启 Firefox 后会失效，需要重新载入。',
          style: style,
        ),
      ];
    }
    final url = _platform == BrowserExtensionPlatform.edge
        ? 'edge://extensions'
        : 'chrome://extensions';
    return [
      Text(
        '1. 打开浏览器，在地址栏输入 $url 并按回车。\n'
        '2. 开启「开发者模式」。\n'
        '3. 点击「加载已解压的扩展程序」，选择扩展文件夹。',
        style: style,
      ),
    ];
  }

  Widget _buildInstructions(MacPalette p) {
    final rows = <Widget>[];
    if (_isFirefox) {
      rows.addAll([
        _WizardStepRow(
          number: '1',
          text: '打开 Firefox，在地址栏输入 about:debugging#/runtime/this-firefox。',
          palette: p,
        ),
        _WizardStepRow(
          number: '2',
          text: '点击「临时载入附加组件」。',
          palette: p,
        ),
        _WizardStepRow(
          number: '3',
          text: '选择刚才 Downie 打开的文件夹里的 manifest.json。',
          palette: p,
        ),
      ]);
    } else {
      final url = _platform == BrowserExtensionPlatform.edge
          ? 'edge://extensions'
          : 'chrome://extensions';
      rows.addAll([
        _WizardStepRow(
          number: '1',
          text: '打开您的浏览器，在地址栏输入 $url 并按回车，进入扩展页面。',
          palette: p,
        ),
        _WizardStepRow(
          number: '2',
          text: '页面上有一个「开发者模式」开关 - 请确认它已打开。',
          palette: p,
        ),
        _WizardStepRow(
          number: '3',
          text: '点击「加载已解压的扩展程序」按钮，然后选择刚才 Downie 打开的文件夹。',
          palette: p,
        ),
      ]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '接下来的部分需要你自己完成。不过别担心，并不难。',
          style: MacText.style(
            size: 13.5,
            weight: FontWeight.w600,
            color: p.textPrimary,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 16),
        ...rows,
        if (_exportPath != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: p.hover,
              borderRadius: BorderRadius.circular(6),
            ),
            child: SelectableText(
              _exportPath!,
              style: MacText.style(size: 11.5, color: p.textPrimary),
            ),
          ),
        ],
        if (_target == null) ...[
          const SizedBox(height: 10),
          Text(
            _isFirefox
                ? '未检测到 Firefox，请手动打开 Firefox 的扩展调试页。'
                : '未检测到 Chrome / Edge 等 Chromium 浏览器，请手动打开浏览器扩展页。',
            style: MacText.style(
              size: 11.5,
              color: p.textSecondary,
              height: 1.4,
            ),
          ),
        ],
        if (_isFirefox) ...[
          const SizedBox(height: 10),
          Text(
            'Firefox 临时扩展在重启浏览器后会失效，需要重新载入。',
            style: MacText.style(
              size: 11.5,
              color: p.textSecondary,
              height: 1.4,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          '安装后在视频页面点击工具栏按钮、右键菜单，或按快捷键 Ctrl+Shift+D '
          '即可发送到 Downie。',
          style: MacText.style(
            size: 12,
            color: p.textSecondary,
            height: 1.45,
          ),
        ),
      ],
    );
  }
}

class _WizardBrowserIcons extends StatelessWidget {
  const _WizardBrowserIcons();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Image.asset(
          'assets/browser_icons/chrome.png',
          width: 30,
          height: 30,
          filterQuality: FilterQuality.high,
        ),
        const SizedBox(width: 12),
        Image.asset(
          'assets/browser_icons/edge.png',
          width: 30,
          height: 30,
          filterQuality: FilterQuality.high,
        ),
        const SizedBox(width: 12),
        Image.asset(
          'assets/browser_icons/firefox.png',
          width: 30,
          height: 30,
          filterQuality: FilterQuality.high,
        ),
      ],
    );
  }
}

class _WizardStepRow extends StatelessWidget {
  final String number;
  final String text;
  final MacPalette palette;

  const _WizardStepRow({
    required this.number,
    required this.text,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: palette.dark
                  ? const Color(0xFF3A3A3D)
                  : const Color(0xFFE7E7EA),
              border: Border.all(color: palette.panelBorder, width: 0.5),
            ),
            child: Text(
              number,
              style: MacText.style(
                size: 11,
                weight: FontWeight.w600,
                color: palette.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: MacText.style(
                size: 12.5,
                color: palette.textPrimary,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WizardButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool primary;

  const _WizardButton({
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    final enabled = onTap != null;
    final bg = primary
        ? (enabled ? p.accent : p.accent.withValues(alpha: 0.35))
        : (enabled
              ? (p.dark ? const Color(0xFF3A3A3D) : const Color(0xFFE7E7EA))
              : p.hover);
    final fg = primary
        ? Colors.white
        : (enabled ? p.textPrimary : p.textTertiary);
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 28,
          constraints: const BoxConstraints(minWidth: 64),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: primary ? Colors.transparent : p.panelBorder,
              width: 0.5,
            ),
          ),
          child: Text(
            label,
            style: MacText.style(
              size: 12.5,
              weight: FontWeight.w500,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}
