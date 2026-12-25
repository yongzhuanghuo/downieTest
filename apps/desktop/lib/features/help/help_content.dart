import '../../shared/branding/app_brand.dart';

/// 帮助主题。
class HelpTopic {
  /// 稳定标识，供其他页面跳转定位到指定主题。
  final String? id;
  final String title;
  final String summary;
  final List<String> paragraphs;

  const HelpTopic({
    this.id,
    required this.title,
    required this.summary,
    required this.paragraphs,
  });
}

/// 自定义视频提取帮助主题的稳定 id。
const String kUgeHelpTopicId = 'uge';

/// 帮助内容为自有文案，布局参考常见下载器帮助窗口。
final List<HelpTopic> kHelpTopics = [
  const HelpTopic(
    title: '快速开始',
    summary: '第一次使用？从这里开始。',
    paragraphs: [
      '1. 点击主窗口底部左侧的 +，粘贴视频链接；也可以把浏览器地址直接拖进窗口。\n'
          '2. 解析完成后选择画质/后处理，点击「添加下载」。\n'
          '3. 任务会直接出现在主窗口队列里。',
      '一次可以粘贴多条链接（每行一条或混在分享文案里），应用会逐条解析并入队。'
          '勾选「展开列表」后，播放列表链接最多展开 200 个视频。'
          '下载中可以暂停/继续；等待中的任务可以调整优先级。',
      '抖音、B 站等站点使用内置站点插件；其他站点默认走 yt-dlp。'
          '需要登录的站点会自动弹出内置登录窗口，登录后 cookie 保存在本地。',
      '如果某个站点解析失败，可以打开「用户自定义视频提取」，'
          '在打开的页面里播放视频，再选择捕获到的媒体地址。',
    ],
  ),
  const HelpTopic(
    title: '下载选项',
    summary: '画质、字幕、封面和音频。',
    paragraphs: [
      '解析完成后可以选择视频画质、MP4/MP3 等格式。'
          '偏好设置 → 字幕、音频与封面可以设置新任务是否下载字幕、保存封面和音频格式；'
          '等待中的任务也可以从行内操作菜单单独切换。',
      '下载行内可以切换画质（等待中）、后处理方式、字幕/缩略图，或暂停/继续。'
          'B 站、抖音等站点使用原生站点插件；YouTube、Instagram、TikTok、X 等'
          '目前主要走 yt-dlp，登录后成功率更高。',
    ],
  ),
  const HelpTopic(
    title: '选择画质',
    summary: '如何选择 1080P、4K 或纯音频。',
    paragraphs: [
      '解析结果会列出当前可用的画质。B 站高画质通常需要登录，'
          '部分番剧需要大会员。',
      '如果没有看到 4K，先确认站点本身提供 4K、账号有权限，'
          '并在站点登录窗口完成登录后重新解析。',
    ],
  ),
  const HelpTopic(
    title: '设置',
    summary: '下载目录、并发数、主题和更新。',
    paragraphs: [
      '在「设置」里可以修改下载目录、并行下载数、是否下载完成后自动打开文件夹、'
          '系统通知、下载完成提示音、主题模式、开机自启动、代理、历史保留时间和默认后处理/字幕。',
      '下载位置面板支持文件名模板（{title}/{extractor}/{id}/{date}）和按站点分文件夹。',
      '「关于」里可以查看版本、yt-dlp 版本并手动检查更新。'
          '应用自身的新版本会在启动时自动检查。',
    ],
  ),
  const HelpTopic(
    title: '自动化添加',
    summary: '从脚本、快捷指令或命令行把链接交给应用。',
    paragraphs: [
      'macOS 可以用 open -a Downie4 <链接>，也可以使用自定义协议：\n'
          'downie4://XUOpenURL?url=<编码后的链接>&postprocessing=mp4\n'
          '可选参数：title、destination（保存目录）、'
          'postprocessing=mp4/audio、action=open_in_uge。',
      'Windows 安装版会注册 downie4:// 协议；也可以直接运行 '
          'Downie4.exe "downie4://..."。自动化请求不会弹出保存位置询问，'
          '未指定 destination 时使用全局下载目录。',
      '出于安全考虑，只接受 http/https 链接；file:// 等本地路径会被忽略。',
    ],
  ),
  const HelpTopic(
    title: 'CSV / XML 导入',
    summary: '批量导入链接、标题和保存目录。',
    paragraphs: [
      'CSV 表头需要包含 url 和 title，可选 path：\n'
          'url,title,path\n'
          'https://example.com/a,示例标题,/Users/me/Videos\n\n'
          'XML 使用 <downloads> 根元素，每个 <download> 包含 '
          '<url>、<title>，可选 <path>。',
      '通过「文件 → 从文件导入…」选择 .csv/.xml，或直接把内容粘贴到添加链接面板。'
          '导入时会跳过播放列表展开，path 作为该任务的独立保存目录。',
    ],
  ),
  const HelpTopic(
    title: '浏览器插件',
    summary: 'Chrome / Edge 等 Chromium 内核浏览器 / Firefox 扩展的安装和使用。',
    paragraphs: [
      '支持 Chrome、Edge、Brave、Opera、Vivaldi、Chromium 等 Chromium 内核浏览器，'
          '以及 Firefox（Safari 原生扩展暂未提供）。'
          '扩展可以把当前网页、右键选中的链接直接发送到 Downie 并加入下载队列，'
          '不需要填写 token 或配置端口。',
      '安装步骤（Chromium 内核浏览器）：\n'
          '1. 打开「偏好设置 → 浏览器插件」，点击 Chromium 内核浏览器图标。\n'
          '2. 在向导里点击「继续」，程序会从服务器下载扩展包；下载完成后点「继续」。\n'
          '3. 点击「选择文件夹…」，选择一个保存扩展的目录；程序会显示并打开导出的文件夹。\n'
          '4. 在浏览器地址栏打开对应的扩展页：'
          'Chrome 为 chrome://extensions，Edge 为 edge://extensions，'
          'Brave 为 brave://extensions。\n'
          '5. 打开右上角「开发者模式」/「开发人员模式」。\n'
          '6. 点击「加载已解压的扩展程序」，选择第 3 步打开的 Downie Extension 文件夹。',
      '安装步骤（Firefox）：\n'
          '点击 Firefox 图标，按向导下载并选择保存目录；程序会打开 Firefox 的 '
          'about:debugging#/runtime/this-firefox 页面。点击「临时载入附加组件」，'
          '选择 Downie Extension Firefox 文件夹里的 manifest.json。'
          'Firefox 临时扩展在浏览器重启后会失效，需要重新载入。',
      '安装后如果工具栏没有显示图标，点浏览器右上角的扩展图标（拼图按钮），'
          '把 Downie4 固定到工具栏。扩展会直接从该文件夹运行，安装后不要移动或删除这个文件夹。',
      '使用方法：\n'
          '• 点击工具栏的 Downie4 图标：发送当前页面。\n'
          '• 在页面空白处右键：发送当前页面，或直接选择「[MP4]」「[仅音频]」。\n'
          '• 在链接上右键：发送该链接。\n'
          '• 按 Ctrl+Shift+D：发送当前标签页。\n'
          '发送后应用会切到前台并开始解析、加入下载队列。',
      '第一次在 Chrome / Edge 发送时，浏览器可能会弹出「此站点正在尝试打开 Downie。」'
          '的外部协议确认框：勾选「始终允许」，再点「打开」即可；之后不会再询问。',
      '扩展选项：在浏览器扩展管理页打开 Downie4 的「选项」，可以勾选'
          '「发送链接后关闭标签页」。如果之前加载过旧版扩展、或应用升级后发送无反应，'
          '请到扩展管理页点一下「重新加载」，或删除后按上面的步骤重新加载一次。',
      '不用扩展也可以把链接拖到 Dock 图标、复制粘贴到 Downie 主窗口，'
          '或使用「高级」里的浏览器书签脚本作为备用。',
    ],
  ),
  const HelpTopic(
    title: '后处理',
    summary: '合并、转码和自定义后处理。',
    paragraphs: [
      'HLS/DASH 等分离音视频流下载完成后会自动用 ffmpeg 合并为 MP4。'
          '纯音频可以选择 MP3。',
      '自定义 ffmpeg 后处理脚本会在后续版本提供。',
    ],
  ),
  const HelpTopic(
    title: '历史记录',
    summary: '查看和清理已完成的下载。',
    paragraphs: [
      '「历史记录」保存已完成的下载任务，数据保存在本地 SQLite。'
          '可以打开文件所在目录，也可以从历史中删除单条记录或清空全部。',
      '偏好设置 → 历史记录可以设置保留 7/30/90/365 天或永久；'
          '过期记录在下次启动时清理。清空历史不会删除已经下载到磁盘的文件。',
    ],
  ),
  const HelpTopic(
    title: '音频语言',
    summary: '音轨和音频格式。',
    paragraphs: [
      '在偏好设置 → 字幕、音频与封面里可以设置「自动选择音频标记为」的标签列表，'
          '按顺序优先选择匹配的音轨（不区分大小写）。',
      '「纯音频下载格式」支持 MP3、M4A 和 Opus；下载卡片上的「后处理 → 仅音频」会按该格式转换。',
    ],
  ),
  const HelpTopic(
    title: '需要登录的站点',
    summary: '需要登录的站点怎么处理。',
    paragraphs: [
      '遇到需要登录的站点，解析或下载失败时会弹出内置登录窗口。'
          '登录成功后 cookie 会按站点保存在本地，后续解析/下载自动使用。',
      '如果登录后仍然失败，先在站点的设置里确认账号有权限，'
          '再尝试重新登录或更新 yt-dlp。',
    ],
  ),
  const HelpTopic(
    title: '字幕',
    summary: '字幕下载和格式。',
    paragraphs: [
      '在偏好设置 → 字幕、音频与封面里开启「下载字幕」，'
          '支持 WebVTT、SRT、DFXP、SMPTE-TT 等常见格式，具体取决于站点提供什么。',
      '「自动选择字幕标记为」列表按顺序匹配语言标签（如 zh-Hans、en），匹配到的字幕会自动下载；'
          '字幕下载模式可选择单个匹配文件或多个匹配文件。',
      '等待中的任务可以在下载卡片上单独切换「字幕」和「封面」开关；'
          '设置页里的下载字幕、下载封面是新任务的默认值。',
    ],
  ),
  const HelpTopic(
    id: kUgeHelpTopicId,
    title: '用户自定义视频提取',
    summary: '在内置浏览器中打开网页，自动捕获页面里的媒体地址。',
    paragraphs: [
      '打开方式：点主窗口底部左侧的指南针图标，或从右上角菜单选择「用户自定义视频提取…」；'
          '在「添加链接」面板或「不支持的链接」提示里也可以直接进入。',
      '在窗口顶部的地址栏输入或粘贴网页地址后回车。如果当前网站支持直接解析，'
          '页面顶部会出现提示条，可以点「添加到队列」交回主窗口处理。',
      '播放视频后，右侧「链接」列表会自动收集页面及 iframe 中的媒体地址'
          '（m3u8 / mpd / mp4 / mkv / webm / 音频等）。点行内的信息按钮可以查看类型、'
          '大小、清晰度或分片信息、来源页面和请求地址；右键可以复制链接、重命名或移除。'
          '同一视频的多个 HLS 清晰度可以在「选项」里开关「合并相关 HLS 流」。',
      '点行内的「+」把链接加入主窗口下载队列，也可以点底部「添加全部」。'
          '页面弹出的新窗口默认会被拦截并在顶部提示；需要时在「选项」里开启「允许弹出窗口」，'
          '弹窗会作为独立小窗口打开并继续捕获。',
      '右侧还可以切换到「图片」和「字幕」：图片支持缩略图预览、单张或全部下载；'
          '字幕支持直接下载。保存资源时会自动带上当前页面的 Referer、Cookie 和代理设置。'
          '图片的清理时机和排序方式也在「选项」里设置。',
      '「选项」里还可以切换 User-Agent（Safari / Chrome / 自定义）、开启兼容性脚本层、'
          '开关关闭前未添加提醒。书签按钮可以保存常用页面，地址栏会记住访问历史。',
      '点击窗口上方的问号会回到本帮助说明。自定义提取是兜底能力，'
          'DRM 保护的内容（如 Netflix 正片）无法下载。',
    ],
  ),
  const HelpTopic(
    title: '故障排查',
    summary: '打不开、解析失败、没有速度。',
    paragraphs: [
      'macOS 提示「无法验证开发者」：右键应用 → 打开，或到'
          '「系统设置 → 隐私与安全性 → 安全性」点「仍要打开」。',
      'macOS 提示「已损坏」：打开终端，输入 xattr -cr （末尾有空格），'
          '把 Downie4.app 拖进终端，回车后再打开。',
      '解析失败：先尝试站点登录；仍然失败可以在设置里检查 yt-dlp 更新，'
          '或使用用户自定义视频提取。',
    ],
  ),
  const HelpTopic(
    title: '隐私政策',
    summary: '本地处理，不上传视频内容。',
    paragraphs: [
      '解析和下载在本地完成，不会上传您下载的视频内容。'
          '只有授权校验、版本检查和您主动发送的反馈会联网。',
      '站点 cookie 保存在本地应用数据目录，用于后续解析/下载。'
          '偏好设置 → 家长控制与隐私可以一键清除站点登录数据或下载历史。'
          '反馈和支持报告会通过服务器发送到 ${AppBrand.supportEmail}。',
    ],
  ),
  const HelpTopic(
    title: '下载过多',
    summary: '合理使用和站点条款。',
    paragraphs: [
      '请遵守目标站点的服务条款和当地版权法律，只下载您有权访问的内容。'
          '不要批量滥用或用于商业分发。',
      '应用提供 14 天全功能试用；试用结束后输入授权码继续使用。',
    ],
  ),
  const HelpTopic(
    title: '站点覆盖',
    summary: '支持网站列表与每站下载选项。',
    paragraphs: [
      '设置 → 支持网站里列出了全部支持的网站，可按名称或域名搜索；'
          '勾选左下角「所有网站」可以显示成人站点。',
      '选中站点后可以在右侧调整该站点的下载字幕、自动生成字幕、强制重新编码 HLS/DASH、'
          '本地 M3U8 下载引擎、分块下载、最大同时下载任务数和画质选择；'
          '未修改的项沿用全局设置。',
      '内置原生插件覆盖抖音、B 站、腾讯视频等高频站点，其余站点由 yt-dlp '
          '或通用资源检测处理；遇到无法下载的链接可以通过「请求添加网站支持」反馈。',
    ],
  ),
  const HelpTopic(
    title: '站点专项提示',
    summary: 'B 站、抖音、YouTube 等常见站点。',
    paragraphs: [
      'B 站：普通视频和番剧 ep/ss 链接走原生插件；高画质/番剧可能需要登录或大会员。',
      '抖音：使用内置 a_bogus 签名解析；如果失败，尝试重新解析或更新版本。',
      'YouTube/Instagram/TikTok/X：目前主要走 yt-dlp；遇到登录/风控时先在站点登录窗口完成登录。',
      '其他站点：先在「添加链接」浮层直接解析；失败后尝试「用户自定义视频提取」。',
    ],
  ),
  const HelpTopic(
    title: '高级',
    summary: '代理、日志和引擎更新。',
    paragraphs: [
      '内嵌 yt-dlp 和 ffmpeg，首次运行会复制到应用数据目录。'
          '偏好设置 → 高级里可以手动检查 yt-dlp 更新。',
      '日志按天保存在应用数据目录的 logs/ 下，排查问题时可以查看。'
          '代理可以在偏好设置 → 代理服务器里配置，会传给 yt-dlp。',
      '偏好设置 → 高级可以开启「读取浏览器登录状态」，'
          '让 yt-dlp 复用 Chrome/Safari/Edge/Firefox/Brave 的 cookie；'
          '默认关闭，读取失败不会影响普通下载。',
    ],
  ),
  HelpTopic(
    title: '许可证代码',
    summary: '激活、设备和反激活。',
    paragraphs: [
      '未授权时每天首次启动会显示试用窗口，底部状态栏也会显示「试用剩余 X 天」，'
          '点它随时可以打开。点「输入许可证代码」后填写电子邮箱和许可证代码；'
          '电子邮箱请填您自己的邮箱，它会和许可证代码绑定。',
      '授权默认支持 4 台设备。已授权后，在应用菜单「显示许可证代码…」查看邮箱和代码，'
          '「设备管理…」查看已绑定设备并解绑旧设备，「停用用户许可证」会释放当前设备名额。',
      '许可证代码丢失或设备数量有问题，可以发邮件到 '
          '${AppBrand.supportEmail}，附上购买时使用的邮箱和许可证代码前缀。',
    ],
  ),
];

/// 按稳定 id 或标题查找帮助主题。
HelpTopic? findHelpTopic(String? key) {
  if (key == null || key.isEmpty) return null;
  for (final topic in kHelpTopics) {
    if (topic.id == key || topic.title == key) return topic;
  }
  return null;
}
