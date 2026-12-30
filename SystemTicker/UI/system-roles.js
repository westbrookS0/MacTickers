'use strict';
// macOS executable names, matched exactly. Descriptions cover the component's
// usual role, never what a particular process has open or is doing right now.
// Checked against the system's manual pages, app bundles and XPC services.
const systemRoles=(()=>{
  const roles=new Map();
  function add(names,label,text){
    const role=Object.freeze({label,text});
    for(const name of names.split('|'))roles.set(name,role);
  }

  // Virtualization, web views and graphics
  add('com.apple.Virtualization.VirtualMachine','虚拟机运行服务','让应用在这台 Mac 上运行另一个系统。这里的内存可能包含虚拟机里系统和程序的用量，仅凭此名称看不出是哪台虚拟机。');
  add('com.apple.Virtualization.Installation','虚拟机安装服务','协助虚拟机应用安装虚拟机里的操作系统。');
  add('com.apple.Virtualization.LinuxRosetta','虚拟机内的程序兼容服务','帮助 Linux 虚拟机在 Apple 芯片上运行原本为英特尔处理器编写的程序。');
  add('com.apple.WebKit.WebContent|com.apple.WebKit.WebContent.Development','网页内容渲染','负责显示 Safari 或其他应用里的网页界面，并运行页面脚本。不同页面可能各有一个进程。');
  add('com.apple.WebKit.WebContent.CaptivePortal','网络登录页面','显示连接公共无线网络时可能需要打开的认证或登录页面。');
  add('com.apple.WebKit.GPU','网页图形处理','帮 Safari 和使用系统网页组件的应用绘制图形、处理视频。多个页面可能共用它。');
  add('com.apple.WebKit.Networking','网页网络服务','替 Safari 和应用内的网页收发数据，并管理网页缓存等内容。');
  add('Safari','Safari 浏览器','管理浏览器窗口、标签页和书签。网页内容通常由其他进程负责显示。');
  add('com.apple.SafariPlatformSupport.Helper|SafariLaunchAgent','Safari 辅助服务','协助 Safari 或应用内的网页组件调用 Mac 的系统功能。');
  add('webinspectord','网页调试服务','让开发工具可以检查网页的布局、脚本运行情况和网络请求。');
  add('webprivacyd','网站隐私保护','定期更新浏览网页时用来限制跨网站跟踪的规则。');
  add('WindowServer','窗口画面合成','把各个应用的窗口、菜单和桌面合成屏幕上的画面，并把鼠标等操作交给对应窗口。');
  add('WindowManager','桌面窗口管理','协调窗口在桌面上的位置与排列，支持台前调度等窗口管理功能。');
  add('MTLCompilerService|com.apple.MTLCompilerService|com.apple.MetalCompilerService','图形程序编译','把应用的绘图或计算指令转换成这台 Mac 的图形处理器能执行的程序。');
  add('MTLAssetUpgraderD','图形资源更新','为使用 Metal 图形技术的应用更新预先处理好的图形资源。');
  add('VTDecoderXPCService','视频解码','把压缩的视频还原成可以显示的画面，供播放器、浏览器等应用使用。');
  add('VTEncoderXPCService','视频编码','把画面压缩成视频数据，可供录屏、通话或视频导出使用。');

  // Desktop, apps and system controls
  add('Terminal','终端窗口','显示命令和运行结果，保留可向上翻看的输出。窗口很多或输出很长时会占用更多内存，里面启动的程序通常另列一行。');
  add('Finder','访达文件管理','显示桌面和文件夹，处理文件浏览、复制、移动和打开等操作。');
  add('Dock','程序坞与桌面切换','显示常用和已打开的应用，处理窗口最小化、调度中心和桌面切换。');
  add('com.apple.dock.extra|com.apple.dock.external.extra.arm64|com.apple.dock.external.extra.x86_64','程序坞辅助服务','帮助程序坞显示和更新某些应用图标上的附加内容。');
  add('loginwindow','登录与桌面会话','管理登录后的桌面环境，也负责锁屏、注销以及关机时协调应用退出。');
  add('SystemUIServer','菜单栏状态图标','负责在屏幕右上角显示和更新部分系统菜单及状态图标。');
  add('ControlCenter|ControlCenterHelper','控制中心','显示菜单栏里的快捷控制项，例如无线网络、音量、屏幕亮度和蓝牙。');
  add('UserNotificationCenter|NotificationCenter','通知中心','显示应用通知、通知横幅或通知中心里的内容。');
  add('usernoted|usernotificationsd','通知投递','接收和管理应用发出的通知，交给系统在适当的时候显示。');
  add('donotdisturbd','专注模式与勿扰','根据专注模式和勿扰设置，协调哪些通知可以提醒你。');
  add('StatusKitAgent','状态同步','帮助系统和应用收发状态更新，例如共享的专注模式状态。');
  add('OSDUIHelper','屏幕提示浮层','在屏幕上显示音量、亮度等快捷调节操作的反馈。');
  add('WallpaperAgent','壁纸管理','协调桌面壁纸的选择、加载和切换。');
  add('WallpaperImageExtension','图片壁纸','读取和显示作为桌面背景的图片。大尺寸图片解码后也会占用内存。');
  add('WallpaperVideoExtension|WallpaperDynamicExtension','动态壁纸','为桌面背景或屏幕保护程序加载和显示动态画面。');
  add('WallpaperGradientExtension','渐变壁纸','生成和显示桌面背景中的渐变色。');
  add('chronod','桌面小组件调度','协调桌面和通知中心小组件的内容更新与显示时间。');
  add('WeatherWidget|weatherd','天气数据与小组件','为天气应用和小组件获取、更新或显示天气预报。');
  add('StocksWidget','股市小组件','在桌面或通知中心显示和更新关注的股票行情。');
  add('screencaptureui|screencapture','系统截图工具','处理截屏、区域选择或录屏操作。看到这个名称不能确定屏幕正在录制。');
  add('replayd','屏幕录制与共享服务','为应用提供录屏和屏幕共享功能。这个进程存在并不表示正在录制。');
  add('Preview','预览文稿与图片','打开、显示和标注 PDF 或图片。大图片和多页文稿会用到额外内存。');
  add('TextEdit','文本编辑','打开、编辑和保存纯文本或带格式的文稿。');
  add('Activity Monitor','活动监视器','列出运行中的进程，持续统计处理器、内存、磁盘和网络等用量。');
  add('Console','控制台日志查看','显示系统和应用产生的日志及诊断报告。');
  add('Disk Utility','磁盘工具','查看磁盘和分区信息，提供检查、修复和格式化等功能。');
  add('QuickTime Player','音视频播放与录制','用于播放、剪辑或录制视频和音频，也提供屏幕录制功能。');
  add('Notes|LinkedNotesUIService','备忘录','负责显示、编辑备忘录或提供快速备忘录界面。');
  add('Mail','邮件客户端','收发、整理和显示邮件，管理本地保存的邮件与附件。');
  add('Messages','信息应用','显示消息对话、附件和通知，支持与其他 Apple 设备同步。');
  add('Photos','照片应用','浏览、编辑和整理照片及视频，管理照片图库。');
  add('Music','音乐应用','播放音乐，管理本地媒体资料库和在线音乐内容。');
  add('Calendar','日历应用','显示日程和提醒，管理来自不同账户的日历。');
  add('FaceTime','音视频通话','提供 FaceTime 语音和视频通话界面。');
  add('Shortcuts','快捷指令','编辑和运行由多个操作组成的自动化任务。');
  add('System Settings|System Preferences','系统设置','显示和修改这台 Mac 的各项设置。不同设置页面可能各自占用一个进程。');
  const panels={
    'Wi-Fi':'无线网络',Bluetooth:'蓝牙',VPN:'虚拟专用网络',Network:'网络',PowerPreferences:'电池和电源',
    LoginItems:'登录项与扩展',Storage:'储存空间',AppleIDSettings:'Apple 账户',GeneralSettings:'通用',
    HeadphoneSettingsExtension:'耳机',FamilySettings:'家人共享',ClassroomSettings:'课堂',
    DisplaysExt:'显示器',DesktopSettings:'桌面与程序坞',KeyboardSettings:'键盘',TrackpadExtension:'触控板',
    TimeMachineSettings:'时间机器',ControlCenterSettings:'控制中心',AccessibilitySettingsExtension:'辅助功能',
    SecurityPrivacyExtension:'隐私与安全性',SoftwareUpdateSettingsExtension:'软件更新',
    SettingsSystemExtensionController:'系统扩展',MediaExtensionsSettingsController:'媒体扩展',
    FSKitModuleManagement:'文件系统扩展',LegacyPluginEnablement:'旧版插件',DefaultExtensionEnablement:'应用扩展'
  };
  for(const [name,panel] of Object.entries(panels)){
    add(name,'系统设置 · '+panel,'负责展示和管理「'+panel+'」相关选项。设置页面可能在切换后仍保留一段时间。');
  }
  add('FollowUpSettingsExtension','设置提醒','在系统设置里显示需要进一步确认或完成的事项。');
  add('PowerChime','电源连接提示音','在接入电源等情况下播放系统提示音。');
  add('System Information','系统信息','汇总硬件、软件和网络配置，供查看这台 Mac 的详细信息。');

  // Keyboard, language, accessibility
  add('SCIM_Extension|SCIM','简体中文输入法','处理拼音等输入，生成候选字词并把选中的中文送到当前应用。');
  add('TCIM_Extension|TCIM','繁体中文输入法','处理繁体中文输入，提供候选字词和选字功能。');
  add('TextInputMenuAgent|TextInputSwitcher','输入法切换','显示当前键盘和输入法，处理切换输入来源时的菜单与提示。');
  add('imklaunchagent','输入法启动服务','启动选中的输入法，并处理输入法意外退出后的恢复。');
  add('PAH_Extension|PressAndHold','长按按键选字','长按字母键时显示带重音等可选字符。');
  add('AppleSpell','拼写检查','为文字编辑框提供拼写检查和纠错建议。');
  add('translationd','系统翻译','为选中文本后的翻译等系统功能提供语言处理服务。');
  add('DictationIM','语音听写','把听写功能识别出的文字送到输入框，也可处理听写指令。');
  add('corespeechd|localspeechrecognition','系统语音识别','为听写、Siri 等功能处理语音识别请求。仅凭这个进程无法判断麦克风是否在使用。');
  add('Siri|assistantd|assistant_service|SiriNCService','Siri 语音助手','处理语音助手的请求，协调系统功能和应用提供回答或执行操作。');
  add('siriknowledged|parsecd','Siri 与系统搜索','为 Siri 或系统搜索查找信息，提供相关结果和建议。');
  add('siriactionsd','快捷指令执行服务','协助快捷指令和 Siri 调用应用提供的操作。');
  add('sirittsd|com.apple.speech.speechsynthesisd|com.apple.SiriTTSService.TrialProxy','语音合成','为 Siri 或系统朗读功能提供把文字转换成语音所需的服务。');
  add('voicebankingd','个人声音服务','为辅助功能中的「个人声音」管理生成和使用合成声音所需的数据。');
  add('universalaccessd|UniversalAccessControl','辅助功能服务','支持缩放、键盘控制等功能，帮助有不同操作需求的用户使用 Mac。');
  add('universalAccessAuthWarn','辅助功能授权提示','显示应用请求通过辅助功能操作电脑时的权限提示。');
  add('heard','听觉辅助功能','为系统的听觉辅助设置和相关设备提供后台支持。');
  add('axassetsd','辅助功能资源','管理辅助功能使用的资源文件，例如语音相关资源。');
  add('fontd|fontworker','字体管理','检查和登记字体，让应用能够找到并显示已安装的字体。');

  // Files, local search and iCloud
  add('Spotlight','聚焦搜索','显示 Mac 的搜索框和结果，方便快速找到应用、文件和系统设置。');
  add('mds|mds_stores','聚焦搜索索引','维护文件搜索用的索引。新装应用、接入磁盘或大量文件变化时，整理索引可能需要更多资源。');
  add('mdworker|mdworker_shared|mdbulkimport|mdwrite','文件索引处理','读取或整理文件的名称、属性和可搜索内容，让聚焦搜索能更快找到它们。');
  add('corespotlightd|managedcorespotlightd|spotlightknowledged','应用内容索引','整理应用提供的可搜索内容，让聚焦搜索能找到应用内的项目。');
  add('com.apple.Notes.SpotlightIndexExtension','备忘录搜索索引','把备忘录中可供搜索的信息整理到系统搜索索引里。');
  add('QuickLookUIService|quicklookd|QuickLookSatellite','文件快速预览','在访达按空格键等场景中显示文件预览，省去启动完整应用的步骤。');
  add('com.apple.quicklook.ThumbnailsAgent|ImageThumbnailExtension|PackageThumbnailExtension|OfficeThumbnailExtension|TextThumbnailExtension|AudiovisualThumbnailExtension','文件缩略图','为访达等应用生成文件的小幅预览图。浏览图片或视频很多的文件夹时可能更忙。');
  add('iconservicesagent|iconservicesd','图标生成与缓存','从应用和系统资源中提取图标，供访达、程序坞等界面显示。');
  add('fileproviderd','云盘与访达文件协调','帮助云盘把在线文件显示在访达里，协调本地副本和云端文件的更新。');
  add('bird|com.apple.CloudDocs.iCloudDriveFileProvider','iCloud 云盘同步','协调 iCloud 云盘中文件的上传、下载和变更，让不同设备看到一致的内容。');
  add('cloudd','应用数据云同步','帮助使用 iCloud 的应用保存和同步数据。仅凭这个名字无法区分具体应用。');
  add('syncdefaultsd|CloudSettingsSyncAgent','应用偏好同步','通过 iCloud 在设备之间同步应用设置等小量数据。');
  add('sharedfilelistd','最近使用与收藏','维护应用的「打开最近使用」列表和访达侧边栏的部分快捷入口。');
  add('pboard','系统剪贴板','在应用之间传递复制和粘贴的文字、图片等内容。大图片等数据可能暂时保留在内存里。');
  add('pbs','系统服务菜单','查找应用提供的快捷操作，填充菜单栏或右键菜单里的「服务」选项。');
  add('fseventsd','文件变更记录','记录磁盘上文件和文件夹的变化，供搜索、备份和同步等功能使用。');
  add('backupd|backupd-helper','时间机器备份','协调文件备份和备份记录维护，供以后恢复文件使用。');
  add('diskarbitrationd','磁盘挂载管理','在插入或推出存储设备时，协调系统和应用对磁盘的访问。');
  add('DiskUnmountWatcher','磁盘推出处理','留意磁盘卸载事件，清理相关的临时访问凭据。');
  add('deleted|deleted_helper|CacheDeleteExtension','缓存与可释放空间管理','估算可以回收的缓存空间，在系统需要腾出磁盘空间时协调清理。');

  // Devices, calls, wireless and network
  add('WiFiAgent|airportd','无线网络连接','协助 Mac 查找和接入无线网络，并处理连接状态变化。');
  add('sharingd|AirDrop','隔空投送与接力','发现附近的设备，为隔空投送、接力和个人热点等功能提供支持。');
  add('ShareSheetUI','系统分享菜单','显示分享面板，让你选择通过哪款应用或哪台设备发送内容。');
  add('rapportd|useractivityd','跨设备接力','协调附近 Apple 设备之间的接力功能，例如在另一台设备上继续操作。');
  add('UniversalControl','通用控制','让一套键盘和鼠标在附近的 Mac 或 iPad 之间切换使用。');
  add('AirPlayUIAgent','隔空播放界面','显示无线投屏和音视频播放设备的选择与连接状态。');
  add('SidecarRelay','随航辅助显示','支持把 iPad 用作 Mac 的扩展或镜像显示器。');
  add('ContinuityCaptureAgent','连续互通相机','协助 Mac 应用调用附近 iPhone 的相机或接收拍摄内容。');
  add('bluetoothuserd|bluetoothd|BTLEServerAgent','蓝牙设备服务','处理蓝牙设备的发现、连接和通信，例如耳机、键盘或鼠标。');
  add('audioaccessoryd','音频配件管理','协调耳机等音频配件的配对、连接和设备状态。');
  add('gamecontrolleragentd','游戏手柄管理','帮助应用识别和使用连接到 Mac 的游戏控制器。');
  add('USBAgent','USB 设备管理','响应 USB 设备连接或断开，协调相关系统操作。');
  add('usbmuxd|AMPDeviceDiscoveryAgent|AMPDevicesAgent','移动设备连接','帮助 Mac 识别 iPhone、iPad 等设备并与它们通信。');
  add('MobileDeviceUpdater','移动设备支持更新','协助安装 Mac 连接和管理 iPhone、iPad 所需的支持软件更新。');
  add('icdd|ptpcamerad','相机与图片导入','识别相机等设备，协助应用浏览和导入照片。');
  add('coreaudiod','系统音频服务','在应用和扬声器、耳机、麦克风之间传递音频，协调播放和录音。');
  add('AudioComponentRegistrar|com.apple.audio.ComponentTagHelper','音频插件管理','登记和识别音频插件，供音乐制作或其他音频应用调用。');
  add('mediaremoteagent|mediaremoted','媒体播放控制','把键盘或控制中心的播放、暂停和切歌操作交给相应应用。');
  add('callservicesd|CommCenter','通话管理','协助系统处理来电和拨号，包括在 Mac 上接听来自 iPhone 的电话。');
  add('avconferenced','音视频通话服务','协助 FaceTime 等应用处理通话中的音频、视频和网络传输。');
  add('imagent|identityservicesd','信息与通话账户服务','为 iMessage、FaceTime 等功能管理设备注册和消息通信。');
  add('MessagesBlastDoorService','消息内容隔离处理','在受限制的环境里解析收到的消息内容，减少异常数据影响其他应用的风险。');
  add('IMAutomaticHistoryDeletionAgent','信息历史保留管理','根据信息应用的保留时长设置，管理到期的旧消息。');
  add('nsurlsessiond','后台网络传输','替应用在后台处理上传和下载。应用窗口关闭后，传输任务仍可能继续。');
  add('mDNSResponder|mDNSResponderHelper','域名与局域网发现','帮助应用把网址转换成网络地址，并发现局域网内的打印机等设备。');
  add('networkserviceproxy','Apple 网络服务代理','帮助部分 Apple 系统服务通过代理建立网络连接。');
  add('neagent|nehelper|nesessionmanager','网络扩展管理','协助系统运行和管理 VPN、网络过滤等扩展，具体功能取决于已安装的扩展。');
  add('configd','系统配置服务','维护网络等系统配置，并在连接或设置变化时通知相关应用。');
  add('apsd','推送通知连接','维护与 Apple 推送服务的连接，让应用能收到新的通知。');

  // App data, identity and privacy
  add('photolibraryd|cloudphotod','照片图库管理','维护照片、视频和相册记录，协助图库更新及云端同步。');
  add('mediaanalysisd|photoanalysisd','照片与视频分析','为照片搜索和分类分析图像或视频内容，例如识别场景与物体。');
  add('AMPLibraryAgent|AMPArtworkAgent|itunescloudd','媒体资料库管理','为音乐和视频应用维护媒体信息、封面或云端资料库内容。');
  add('contactsd','通讯录数据服务','帮助获得权限的应用读取、更新和同步联系人。');
  add('calaccessd|CalendarAgent','日历数据服务','管理日历账户中的日程，向相关应用提供事件信息。');
  add('remindd','提醒事项服务','管理提醒事项列表和到期提醒，协助更新设备之间的数据。');
  add('mobiletimerd','闹钟和计时器','管理闹钟和倒计时，在到点时发出提醒。');
  add('homed','智能家居服务','支持家庭应用管理配件、家庭成员和自动化操作。');
  add('familycircled','家人共享服务','维护家庭成员和共享项目的相关信息。');
  add('UsageTrackingAgent|ScreenTimeAgent','屏幕使用时间','支持应用使用时长统计和使用限额管理。');
  add('studentd','课堂辅助服务','支持学校的「课堂」应用管理学生设备。未设置课程时也可能运行。');
  add('suggestd|proactived|duetexpertd|AppPredictionIntentsHelperService','系统智能建议','为系统提供个性化建议，例如推荐可能要用的应用或相关内容。');
  add('linkd','应用快捷操作','帮助系统通过快捷指令等入口调用应用提供的功能。');
  add('knowledge-agent|ContextStoreAgent|BiomeAgent|IntelligencePlatformComputeService','系统个性化处理','为系统整理或处理与设备使用情况相关的信息，供个性化功能使用。');
  add('biomesyncd','跨设备数据同步','在登录同一 Apple 账户的设备之间同步部分系统数据。');
  add('com.apple.geod|geod|geodMachServiceBridge|mapssyncd','地图与地理信息','为地图和其他应用提供地点查询、地图数据或同步服务。');
  add('locationd|CoreLocationAgent','定位服务与授权','协调位置请求或显示定位权限提示。出现这个名称不能确定正在获取位置。');
  add('routined','常去地点分析','根据获准使用的位置记录，整理常去地点和出行规律。');
  add('searchpartyuseragent|findmydevice-user-agent|findmylocateagent|findmydeviced','查找设备服务','为「查找」功能协调设备或物品的位置和状态信息。');
  add('accountsd|akd','账户登录管理','协助应用和系统管理已添加的账户，处理登录状态或身份验证。');
  add('iCloudNotificationAgent|iCloudUserNotificationsd','iCloud 通知','向用户显示与 iCloud 账户和云服务状态相关的提醒。');
  add('trustd','证书可信性检查','检查网站或软件提供的数字证书，帮助系统判断是否信任对方。');
  add('securityd|secd','钥匙串与凭据管理','帮助系统和获准的应用安全保存或读取登录凭据、证书等信息。');
  add('TrustedPeersHelper|Keychain Circle Notification|CloudKeychainProxy|cdpd','iCloud 数据保护','协助管理受信任的设备和受保护数据的同步，例如 iCloud 钥匙串。');
  add('coreauthd|coreautha|AuthenticationServicesAgent','身份验证服务','协调密码、触控 ID 等身份确认流程，必要时显示验证界面。');
  add('ctkd|ctkahp','智能卡身份验证','为使用智能卡或安全令牌进行身份验证的应用提供支持。');
  add('PasswordBreachAgent','密码安全提醒','协助系统检查已保存的密码是否存在泄露风险。进程出现本身并不表示密码发生泄露。');
  add('swcd','网站与应用关联','维护网站和应用之间的关联，支持共享登录凭据和直接用应用打开链接。');
  add('tccd','隐私权限管理','根据已授予的权限，处理应用访问麦克风、相机、文件等资源的请求。');
  add('sandboxd|secinitd','应用访问限制','协助系统为程序设置或检查访问限制，控制程序能使用的资源。');
  add('com.apple.Safari.SafeBrowsing.Service','网页风险检查','帮助 Safari 识别可能有欺诈或恶意内容的网站。');
  add('passd','钱包与支付服务','为 Apple 钱包和 Apple Pay 提供凭证与支付相关服务。');
  add('ssh-agent','远程登录密钥代理','在授权范围内替远程登录或代码托管工具完成密钥验证，减少反复输入密码。');

  // Core services, resources and diagnostics
  add('kernel_task','系统内核任务','代表 macOS 内核的工作，包括设备驱动、内存分配和硬件管理。系统调节温度时，这一项的处理器读数也可能升高。');
  add('launchd','系统进程启动管理','按需要启动和管理系统服务、登录项及后台任务。');
  add('sysmond','系统用量采集','向活动监视器等工具提供各个进程的资源用量。');
  add('dynamic_pager','内存交换管理','协助系统管理磁盘上的交换文件，在内存紧张时为暂时不用的数据提供存放空间。');
  add('ReportMemoryException|ReportSystemMemory','内存诊断报告','在系统需要分析内存压力或程序超出用量限制时，整理内存使用记录。');
  add('ReportCrash|CrashReporterSupportHelper','程序崩溃报告','在程序异常退出后收集诊断信息，帮助定位出错原因。');
  add('logd|diagnosticd|diagnostics_agent','系统日志与诊断','收集或整理系统和应用的运行日志，供排查问题使用。');
  add('feedbackd','系统反馈服务','为反馈助理等功能收集和处理问题反馈。');
  add('watchdogd','系统响应监测','检查关键系统服务是否仍有响应，帮助系统在卡住时恢复。');
  add('powerd','电源管理','协调电池和电源设置，处理屏幕休眠、电脑睡眠与唤醒等操作。');
  add('caffeinate','暂时阻止休眠','按照启动时的选项，让电脑或屏幕在一段时间内保持唤醒，常用于等待长任务完成。');
  add('thermalmonitord|thermald','系统温度管理','监测设备的热状态，协助系统在温度升高时调整运行负载。');
  add('cfprefsd','偏好设置管理','替应用和系统读取、保存及缓存选项设置。');
  add('UserEventAgent','系统事件处理','在设备或系统状态变化时，调用对应组件处理这些事件。');
  add('distnoted','程序间事件通知','在不同进程之间传递状态变化等内部通知，通常不会直接显示在屏幕上。');
  add('lsd|CoreServicesUIAgent','应用启动与打开方式','协助系统选择用哪个应用打开文件或链接，并处理相关提示。');
  add('talagentd','应用状态管理','协助 macOS 管理应用的运行和恢复状态。');
  add('containermanagerd','应用数据目录管理','管理应用和插件各自独立的数据存储区域。');
  add('pkd|extensionkitservice|PlugInLibraryService','应用扩展管理','帮助系统发现和运行应用提供的插件，例如文件预览或分享扩展。');
  add('sysextd|systemextensionsctl','系统扩展管理','管理网络过滤、硬件驱动等系统扩展的注册与运行状态。');
  add('backgroundtaskmanagementd|BackgroundTaskManagementAgent','后台任务与登录项管理','管理应用安装的登录项和后台任务，必要时通知用户这些项目发生了变化。');
  add('ManagedSettingsAgent|dmd','设备管理与设置限制','为设备管理或使用限制功能处理设置和规则。');
  add('ViewBridgeAuxiliary|UIKitSystem|com.apple.hiservices-xpcservice','应用界面辅助服务','帮助不同系统组件协调和显示应用界面中的内容。');
  add('AquaAppearanceHelper','系统外观服务','协助应用跟随系统外观设置显示界面，例如浅色或深色模式。');
  add('App Store|appstoreagent|appstorecomponentsd|storeuid','应用商店服务','帮助 App Store 显示应用信息，处理下载、安装或更新。');
  add('commerce|amsaccountsd|storeaccountd|storekitagent','商店账户与购买服务','处理 Apple 媒体服务或应用商店的账户和购买状态。');
  add('softwareupdated|SoftwareUpdateNotificationManager','系统软件更新','检查、下载或提示安装 macOS 和相关软件更新。');
  add('mbuseragent','设置助理','帮助 Mac 完成首次开机或系统升级后的设置步骤。');
  add('AboutExtension','关于本机','在系统设置中显示这台 Mac 的机型、系统版本等信息。');
  add('com.apple.Virtualization.AppleVirtualPlatformIdentity','虚拟机身份服务','为虚拟机管理识别虚拟硬件所需的身份信息。');
  add('com.apple.gpusw.ParavirtualizedGraphicsGPUTask','虚拟机图形处理','协助虚拟机使用 Mac 的图形处理器来绘制画面。');

  // Helpers shipped with the macOS frameworks used on this machine
  add('adprivacyd','广告隐私设置','管理 Apple 广告的隐私选项，例如是否允许个性化广告。');
  add('amsengagementd','Apple 媒体服务界面','为 Apple 的媒体应用处理服务消息、链接和部分缓存数据。');
  add('businessservicesd','商家消息服务','协助「信息」应用处理与商家的对话。进程存在不能说明正在与商家聊天。');
  add('CarbonComponentScannerXPC','音频组件扫描','帮助系统查找兼容的音频插件，让处理声音的应用可以使用它们。');
  add('CloudTelemetryService','云服务诊断','帮助系统记录云服务的运行状况，供分析同步和连接等问题。');
  add('com.apple.accessibility.mediaaccessibilityd','媒体辅助功能','为视频播放等场景管理字幕样式和其他辅助功能选项。');
  add('contentlinkingd','跨应用内容关联','帮助系统在备忘录、文稿和网页等内容之间建立或查找相关链接。');
  add('csnameddatad','系统共享数据服务','帮助系统组件按名称存取共享数据。这个名称没有指明哪款应用在使用它。');
  add('CursorUIViewService','文字输入提示','在输入光标附近显示与输入法或键盘状态相关的提示。');
  add('devicecheckd','设备验证服务','协助应用向服务端验证设备，用于减少重复领取优惠等滥用行为。');
  add('milod','位置感知辅助服务','为系统的位置感知功能提供支持。仅凭进程名无法判断具体位置或正在使用它的应用。');
  add('ndoagent','新设备服务提醒','为新设备提供设置和 AppleCare 等服务相关的提示。');
  add('nsattributedstringagent','富文本处理','帮助应用处理带有字体、颜色或排版样式的文字内容。');
  add('triald|triald_system','系统功能配置','管理部分系统功能的试验和调优配置，例如搜索建议或电源管理的参数。');
  return roles;
})();
function systemProcessRole(name){return systemRoles.get(name)??null}
