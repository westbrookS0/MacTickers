'use strict';
// Resolve the stored display name, never a live PID. Keep case: in particular,
// the Codex window and the codex command-line process have different jobs.
const appProcessRole=(()=>{
  const roles=new Map();
  function add(names,label,text){
    const role={label,text};
    for(const name of names.split('|'))roles.set(name,role);
  }
  add('Codex|Codex (Aperitif)','Codex 主程序','管理 Codex 的窗口和工作区，协调界面、编程任务和后台工具之间的通信。');
  add('Codex (Aperitif Renderer)|Codex (Renderer)|Codex Helper (Renderer)','Codex 界面渲染','负责显示 Codex 里的对话、代码和文件改动，并响应输入和滚动。打开的内容较多时，界面本身也会占用内存。');
  add('codex|codex-cli','Codex 后台任务','处理编程任务，例如读取项目文件、运行命令和返回执行结果。仅凭这个进程名看不出它对应哪条对话或命令。');
  add('codex-code-mode-host','Codex 代码执行','为 Codex 的工具调用提供代码运行环境，用来执行处理步骤并传回结果。');
  add('Codex (GPU)|Codex (Aperitif GPU)|Codex Helper (GPU)','Codex 图形加速','借助图形处理器绘制和合成 Codex 窗口的画面，例如滚动页面和显示图像。');
  add('Codex (Service)|Codex Helper','Codex 辅助服务','为 Codex 的界面和后台功能提供支持。名称没有标明具体处理的是哪项任务。');
  add('Codex (Alerts)|Codex (Aperitif Alerts)','Codex 通知','帮助 Codex 通过 macOS 显示提醒，例如任务完成时的通知。');
  add('ChatGPT','ChatGPT 主程序','管理桌面应用的窗口、对话和功能入口。界面绘制和工具执行也可能由单独的辅助进程承担。');
  add('SkyComputerUseService','桌面操作助手','为 Codex 的电脑操作功能提供支持，例如与应用窗口交互。服务存在并不代表此刻有操作正在进行。');
  add('bare-modifier-monitor','快捷键监听','识别单独按下的修饰键，例如 Option 或 Control，供应用触发快捷操作。');
  add('Claude|claude|claude.exe','Claude 助手','用于处理 Claude 对话或编程任务。命令行版本还可以调用工具、读取项目文件和运行命令。');
  add('Google Chrome|Chromium|Microsoft Edge|Brave Browser|Firefox|firefox|Arc','网页浏览器','负责打开网页、管理标签页和浏览器窗口。部分页面、扩展和图形工作会由多个辅助进程分担。');
  add('Google Chrome Helper (Renderer)|Chromium Helper (Renderer)|Microsoft Edge Helper (Renderer)|Brave Browser Helper (Renderer)','网页渲染','运行网页或扩展里的脚本，排版并显示页面内容。浏览器可以同时启动多个这样的进程，单看名称无法对应到具体标签页。');
  add('Google Chrome Helper|Google Chrome He|Chromium Helper|Microsoft Edge Helper|Brave Browser Helper','浏览器辅助服务','分担浏览器的后台工作，例如网络连接、音频或存储。仅凭这个通用名称无法判断它正在处理哪个网页。');
  add('Google Chrome Helper (GPU)|Chromium Helper (GPU)|Microsoft Edge Helper (GPU)','浏览器图形加速','为网页绘制、视频显示和窗口合成提供图形加速。多个网页可能共用这个进程。');
  add('Google Chrome Helper (Alerts)','浏览器通知','负责把浏览器和网站的通知显示在 Mac 的通知中心。');
  add('GoogleUpdater|GoogleSoftwareUpdateAgent','谷歌软件更新','检查和安装 Chrome 等谷歌应用的更新。浏览器窗口关闭后也可能短暂运行。');
  add('browser_crashpad_handler|chrome_crashpad_handler|crashpad_handler','崩溃报告助手','为应用收集异常退出时的诊断信息。它通常会提前启动，看到它不代表应用已经崩溃。');
  add('Autoupdate|Updater','软件更新助手','这个名称通常用于检查、下载或安装应用更新。多个应用都可能使用这个名称。');
  add('WeChat|Weixin|微信','微信主程序','管理聊天窗口、消息同步和文件收发。小程序、内置网页和视频播放可能还有独立的进程。');
  add('WeChatAppEx|WeApp','微信小程序与网页','让微信在独立的运行环境里打开小程序和内置网页，处理这些页面的加载与交互。');
  add('WeChatAppEx Helper (Renderer)','微信页面渲染','运行微信小程序或内置网页中的脚本，绘制页面并响应操作。');
  add('WeChatAppEx Helper (GPU)','微信图形加速','帮助微信内置网页和小程序绘制图像、动画和视频画面。');
  add('WeChatHelper|WeChatAppEx Helper','微信辅助服务','为微信主程序、小程序或内置网页分担后台任务。名称没有标出具体聊天或页面。');
  add('XPlayer','媒体播放器','用于解码和播放音视频。在微信中打开视频时，也可能由这个独立的播放器处理。');
  add('QQ|Telegram|Telegram Desktop|WhatsApp|Discord|Slack|Feishu|Lark|DingTalk','即时通信','负责聊天、消息同步、通知或文件传输。即使没有打开聊天窗口，应用也可能保持连接。');
  add('wpsoffice|wps|wpp|et','WPS 办公','用于打开、编辑或预览文档、表格和演示文件。文档里的图片和排版数据也会使用内存。');
  add('wpscloudsvr','WPS 云文档','为 WPS 提供云端文档同步、保存和协作支持。');
  add('promecefpluginhost|promecefpluginhost (Renderer)','WPS 内置网页','帮助 WPS 加载和显示内嵌的网页界面，例如在线功能或插件页面。');
  add('promecefpluginhost (GPU)','WPS 图形加速','帮助 WPS 的内嵌网页处理绘图和画面合成。');
  add('Microsoft Word|Pages','文档编辑','用于编辑、排版和显示文字、图片等文档内容。');
  add('Microsoft Excel|Numbers','电子表格','用于编辑表格、计算公式和展示图表。打开的工作簿和计算结果会占用内存。');
  add('Microsoft PowerPoint|Keynote','演示文稿','用于制作和播放幻灯片，处理页面中的图片、动画和视频。');
  add('CleanMyMac X HealthMonitor','Mac 状态监测','CleanMyMac 的后台监测组件，跟踪电脑的资源使用与健康状态，供菜单栏和提醒功能使用。');
  add('CleanMyMac X Menu','清理工具菜单栏','在菜单栏显示 CleanMyMac 的系统状态和快捷操作。');
  add('AlDente|AlDente Pro','电池充电管理','跟踪电量和充电状态，按设置管理电池充电上限。');
  add('BaiduNetdisk|BaiduNetdisk_mac|netdisk_service','百度网盘','管理网盘文件、上传下载和同步任务。后台服务也可能在等待新的传输请求。');
  add('clash-verge|Clash Verge|verge-mihomo|mihomo','网络代理','管理网络代理和分流规则，用于决定应用的网络连接走哪个出口。');
  add('ECAgentProxy|EasyConnect','远程网络接入','EasyConnect 的网络连接组件，用于通过安全连接访问单位或学校的内部资源。');
  add('Downlink|himawari8','卫星壁纸','获取地球卫星图像并定时更新桌面背景。更新之间通常会等待下一次刷新。');
  add('网易有道翻译|YoudaoDict','有道翻译','提供查词、翻译和取词等功能，可能留在后台等待快捷键。');
  add('NeteaseMusic|QQMusic|Spotify','音乐播放','用于浏览音乐、播放音频和管理播放列表，也可能在后台缓存音频。');
  add('系统行情|SystemTicker','系统行情监测','每秒读取这台 Mac 的资源用量，更新走势图和进程排行，并按设置在本机保存历史。');
  add('Mac Performance Monitor|MacPerfMonitorHelper','系统性能监测','采集处理器、内存等性能数据，供 Mac Performance Monitor 显示电脑运行状态。');
  add('NetTicker','网速监测','统计网络接口的收发流量，用来绘制上传和下载速度的变化。');
  add('zsh|bash|sh|fish|dash|tcsh|csh|ksh','命令解释器','读取终端里输入的命令或脚本，启动其他程序并接收结果。等待输入时也会保留这个进程。');
  add('node|nodejs|bun|deno','脚本运行环境','用于执行 JavaScript 等脚本，常见于开发工具、本地服务和应用后台。名称没有显示具体脚本。');
  add('node_repl','交互式脚本工具','接收并运行一段段 JavaScript 代码，保留变量和执行状态，方便工具连续处理多步任务。');
  add('java|javaw','Java 运行环境','为使用 Java 编写的应用提供运行环境，管理程序代码和内存。进程名不一定是应用的名字。');
  add('ruby|perl|php|lua|Rscript','脚本解释器','读取并运行相应语言的脚本。仅凭解释器的名字看不出正在执行哪个文件。');
  add('swift-driver|swift|swiftc','Swift 构建工具','安排 Swift 源码的编译、检查和链接，生成可运行的程序。');
  add('swift-frontend','Swift 编译器','分析和检查 Swift 源文件，把代码编译成程序的一部分。编译时可能短暂占用较多资源。');
  add('clang|clang++|gcc|g++|cc|cc1|cc1plus|rustc','代码编译器','检查程序源代码并将它编译成可运行程序所需的机器指令。');
  add('xcodebuild|XCBBuildService|cmake|make|ninja|cargo','软件构建工具','按项目配置安排代码编译、依赖处理和打包，也可能同时启动多个编译进程。');
  add('git|git-remote-https','版本管理','管理代码和文件的修改记录，处理项目版本比较、提交或同步。');
  add('Code|Visual Studio Code|Cursor|Xcode','代码编辑器','提供编写和管理项目代码的界面，配合插件完成搜索、提示和调试。');
  add('ffmpeg|ffprobe','音视频处理','读取音视频信息或执行转码、剪辑和格式转换等工作。');
  add('nettop','网络用量统计','按进程或连接统计网络收发数据，网速监测工具也可能调用它。');
  add('curl|wget|aria2c','网络传输工具','向网络服务发出请求，上传或下载数据。无法从名称判断具体地址和文件。');
  add('ssh|scp|sftp','远程连接','建立加密的远程连接，用于登录其他电脑、传输文件或转发网络请求。');
  add('rsync|ditto|cp','文件复制与同步','在目录或设备间复制文件，处理文件内容和目录结构。');
  add('Docker|Docker Desktop|com.docker.backend','容器运行服务','为容器和开发环境提供后台支持，管理虚拟机、镜像和网络连接。');
  return name=>roles.get(name);
})();

function describeProcess(name){
  const exact=appProcessRole(name)||systemProcessRole(name);
  if(exact)return exact;
  if(/^(?:python(?:w)?|pypy)(?:\d+(?:\.\d+)*)?$/i.test(name)){
    return {label:'Python 运行环境',text:'负责执行 Python 脚本或交互式命令。需要查看脚本名时，可在「显示设置」中开启 Python 识别。部分任务可能没有可用的入口信息。'};
  }
  // Only use explicit helper designations, never arbitrary substring matches.
  const helper=/^(.+?) (?:Helper|辅助程序)(?: \((Renderer|GPU|Plugin|Utility|Alerts)\))?$/.exec(name);
  if(helper){
    const roles={
      Renderer:['界面渲染','负责绘制应用页面、运行界面脚本并响应操作。'],
      GPU:['图形加速','帮助应用处理图像、视频和窗口画面合成。'],
      Plugin:['插件运行','为应用单独运行插件，让插件与主窗口分开工作。'],
      Utility:['后台工具','为应用分担网络、存储或其他后台工作。'],
      Alerts:['通知助手','帮助应用显示系统通知。']
    };
    const [label,text]=roles[helper[2]]||['应用辅助进程','分担主应用的工作，名称没有标明具体任务。'];
    return {label,text:'从名称看，这是 '+helper[1]+' 的辅助进程。'+text};
  }
  if(/^com\.apple\.[\w.-]+$/.test(name))return {
    label:'系统组件',text:'名称符合苹果系统组件的命名方式。暂未识别它的具体职责，无法从用量推断正在处理的内容。',unknown:true};
  return {label:'用途待确认',text:'暂未收录这个进程的用途。仅凭名称和用量无法确定它在做什么。如果它仍在运行，可以在「活动监视器」中按名称和进程号核对上级进程。',unknown:true};
}
