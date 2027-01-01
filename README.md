# 轻幕（WallForge）· iOS 移植版

把开源 Android 应用 **轻幕 WallForge**（<https://github.com/feiniaonn/WallForge>，MIT）按 1:1 复刻为原生 iOS App：
Swift 5 + SwiftUI，iOS 16.0+，无第三方依赖（URLSession / AVFoundation / Photos / UniformTypeIdentifiers）。

> 非官方移植，与 Valve、Steam、Wallpaper Engine 官方无任何隶属或授权关系。界面仅简体中文。

---

## 一、先说清楚：哪些 1:1 复刻了，哪些在 iOS 上做不到

原版是 Flutter 界面（`lib/` 49 个文件，约 1.6 万行）+ Kotlin 原生层（`android/`，约 1.47 万行）。iOS 没有对应的系统能力，所以「1:1」只对能落地的部分成立：

| 原版能力（Android） | iOS 移植版 | 说明 |
| --- | --- | --- |
| 创意工坊浏览：搜索、类型快捷 Tab（全部/视频/场景/网页）、8 种排序、筛选弹层（类型+兼容移动设备 / 年龄分级 / 分辨率 / 题材，全选/清空/计数）、竖屏 2–4 列、横屏 2–6 列、无限滚动 + 分页 Dock、下拉刷新、骨架占位、空/错状态 | ✅ 1:1 | 数据走与原版相同的 Web 通路：解析 `steamcommunity.com/workshop/browse` 的 `valve-ssr-data` SSR 数据，无需 Steam 登录 |
| 作品详情：方形封面 + 全屏缩放查看、标题、作者、类型/体积、标签（中文映射）、正文简介（抓 `sharedfiles/filedetails` 页 `#highlightContent`）、工坊 ID + 更新时间 | ✅ 1:1（底部按钮改为「在 Steam 中查看 / 分享」） | 原版底部是「下载 / 订阅」，iOS 版没有登录下载能力，改成打开作品页 |
| 外观：深/浅/跟随系统，品牌色 `#c6ff66`，整套配色（page/surface/control/muted/accent…） | ✅ 1:1 | 颜色值逐项取自 `lib/src/theme.dart` |
| 设置：外观、竖屏每行 2/3/4 列、横屏每行 2–6 列、浏览方式（无限滚动 / 分页）、关于、使用声明 | ✅ 1:1（去掉了「屏幕方向」锁定） | 屏幕方向交给系统旋转 |
| 首次启动「使用声明」闸门：勾选 + 进入轻幕，版本号 revision=2 | ✅ 1:1（补了 iOS 版说明段落） | 声明原文照搬 `lib/src/about_info.dart`，不适用的地方改写为 iOS 事实 |
| 关于页：版本、使用声明、意见反馈（GitHub Issues / 邮箱）、原始项目 | ✅ 1:1 | |
| 本地库（视频/场景/网页分类、正在使用高亮） | ⚠️ 降级：本地导入视频库 | 没有下载就没有「已下载壁纸」。改为从「文件」导入 mp4/mov，列表管理 + 播放 |
| Video 壁纸播放器：循环播放、亮度/音量/横向进度手势、旋转、铺满裁切 | ⚠️ 降级：App 内全屏播放器 | 手势、旋转（0/90/180/270）、铺满/适应、循环都做了；不是桌面/锁屏壁纸 |
| 主屏 / 锁屏动态壁纸（`WallpaperService`） | ❌ 不可能 | iOS 没有第三方动态壁纸接口，iOS 16 起锁屏也不支持 Live Photo 壁纸 |
| Steam 登录（密码 / 扫码 / 令牌）、工坊下载、断点续传、完整性校验、我的订阅 | ❌ 未做 | 需要原生实现 Steam CM 协议栈（JavaSteam 的等价物），工作量与风控都远超本次范围 |
| Scene 场景转换 `scene.pkg → .mpkg` | ❌ 未做 | 产物只能给官方 Android 版 Wallpaper Engine 用，iOS 上没有消费方 |
| Web 壁纸运行时（隔离 WebView、联网白名单、音频桥接、点击互动） | ❌ 未做 | iOS 只可能做 App 内 WKWebView 预览，做不成壁纸 |
| 账号/下载/订阅/日志等桥接能力 | ❌ 未做 | 上表未做项对应的部分 |

> 一句话：**浏览、筛选、详情、设置、声明、本地播放器这些界面和交互是真 1:1；「把壁纸设到桌面」这件事 iOS 系统层就不允许，Steam 登录下载没有实现。**

---

## 二、文件对照（Android 源文件 → iOS 实现）

| Android（WallForge） | iOS（本仓库 `Qingmu/`） |
| --- | --- |
| `lib/src/theme.dart` | `Theme/Theme.swift`（配色、分段按钮、流式布局、状态视图、标签/筛选 chip） |
| `lib/src/filters.dart`（Ranking / Filters / 标签字典 / FilterSheet） | `Models/Filters.swift` + `Features/Home/FilterSheet.swift` |
| `lib/src/models/workshop_item.dart` | `Models/WorkshopItem.swift` |
| `lib/src/services/workshop_repository.dart`（Web SSE 解析 + 详情正文抓取） | `Services/WorkshopRepository.swift` |
| `lib/src/workshop_home_page.dart` + `workshop_pages.dart` | `Services/WorkshopStore.swift` + `Features/Home/HomeView.swift` |
| `lib/src/browse_controls.dart` / `browse_header.dart` | `Features/Home/BrowseControls.swift` + `HomeView.swift` 的 header |
| `lib/src/cover.dart`（WallpaperTile / BrowsePlaceholderCard） | `Features/Home/WallpaperTile.swift` |
| `lib/src/viewer.dart`（Details） | `Features/Detail/DetailView.swift` |
| `lib/src/settings_page.dart` / `layout_settings.dart` | `Features/Settings/SettingsView.swift` + `Services/AppSettings.swift` |
| `lib/src/about_page.dart` / `about_info.dart` | `Features/About/AboutView.swift` + `Features/Usage/UsageNoticeView.swift` |
| `lib/src/library_page.dart` / `movie_page.dart` / `movie_gestures.dart` | `Features/Library/LibraryView.swift` + `Features/Player/*`（`LocalPlayerView`、`LocalPlayerModel`、`VideoSurface`） |

---

## 三、目录与构建

```
qingmu-ios/
├── project.yml                    # XcodeGen 工程定义（Info.plist 也由它生成）
├── .github/workflows/ios.yml      # GitHub Actions：macos-15 编译 + 未签名 ipa
├── tools/make_icon.py             # 重新生成 AppIcon（1024×1024）
└── Qingmu/
    ├── App/                       # QingmuApp、RootView（声明闸门 / 首页）
    ├── Theme/                     # 配色与通用组件
    ├── Models/                    # Filters、WorkshopItem
    ├── Services/                  # 仓库、Store、设置、本地库
    └── Features/                  # Usage / Home / Detail / Settings / About / Library / Player
```

### 云构建（无需 Mac）

```bash
cd qingmu-ios
git init -b main
git add .
git commit -m "feat: 轻幕 WallForge iOS 移植版 v0.1.3"
git remote add origin https://github.com/<你的用户名>/<仓库名>.git
git push -u origin main
```

Actions → iOS Build 跑完后下载 `Qingmu-unsigned-ipa`，用 Sideloadly / AltStore 自签安装（免费 Apple ID 7 天）。

### 有 Mac 时

```bash
brew install xcodegen && xcodegen generate && open Qingmu.xcodeproj
```

---

## 四、原生行为说明

- **工坊请求**：`GET https://steamcommunity.com/workshop/browse/?appid=431960&p=<页>&num_per_page=50&l=schinese&browsesort=<sort>[&days=][&searchtext=][&requiredtags[]=][&excludedtags[]=]`，解析 `<script id="valve-ssr-data">` → `renderContext.queryData` → `queries` 中 `queryKey[0] == "workshop_browse"` 且 `appid/browse_sort/page[/trend_days]` 匹配的那条 `state.data`。与原版 `_decodeBrowse` 完全同一套匹配条件；筛选 `consumer_appid == 431960`、`banned != true`、`Application` 永排除、`兼容移动设备` 时排除 `Web`，再用勾选的标签二次过滤。
- **详情正文**：`GET https://steamcommunity.com/sharedfiles/filedetails/?id=<id>&l=schinese`，取 `#highlightContent` / `.workshopItemDescription` 的 `<div>` 内容，`<br>` 换行、去标签、还原实体。
- **分页与并发**：同一时刻只有一个请求生效（`generation` 令牌），旧的响应直接丢弃；无限滚动每页 50 条、分页模式每页 60 条；滑到倒数 12 张时预取下一页。
- **持久化**：外观 / 列数 / 浏览方式 / 筛选与排序 / 使用声明确认 / 本地库索引都存 `UserDefaults`；本地视频文件在 `Documents/LocalMedia/`。
- **播放器**：`AVQueuePlayer + AVPlayerLooper` 循环；`AVPlayerLayer` 用 `resizeAspect / resizeAspectFill` 切换「适应 / 铺满」；`DragGesture` 左半屏竖滑调亮度、右半屏竖滑调音量、横滑调进度；`rotationEffect` + 交换宽高实现四向旋转；横屏自动旋转播放器界面需系统旋转开启。

---

## 五、真机自测清单

1. 首次启动出现「使用声明」，未勾选时按钮不可用；勾选 → 进入轻幕；杀进程重开不再出现（设置 → 关于 → 使用声明可回看）。
2. 首页默认排序「近一年热门」，类型 Tab「全部」高亮；搜索 `anime` 回车出结果；清空搜索按钮恢复列表。
3. 筛选：类型只留「视频」→ 显示结果，列表只剩视频；点「兼容移动设备」后「网页」变灰且被取消；清空「题材」后按钮变为「请至少选择一项题材」并禁用。
4. 排序切「最新」「最多订阅」「近一天热门」列表刷新；切换后杀进程重开保留筛选与排序。
5. 设置 → 浏览布局：切「分页」后首页底部出现「第 1 / N 页」Dock，翻页可切换并回到顶部；切回「无限滚动」滑到底自动加载下一页，最后显示「已显示全部作品」。
6. 设置 → 外观：浅色/深色/系统三种模式立即生效。
7. 点卡片进入详情：封面、标题、作者、类型/体积、标签、正文简介、工坊 ID 与更新日期齐全；点封面可全屏缩放；底部「在 Steam 中查看」跳到浏览器，「分享」调起系统分享。
8. 首页右上角本地库 → 导入视频 → 选择一个 mp4：列表出现条目；点播放：循环、单指横滑进度、左竖滑亮度、右竖滑音量、双击暂停、轻点显隐控件、旋转按钮四向循环、铺满/适应切换；返回后关闭播放器；删除条目后文件移除。
9. 深色/浅色两套主题下检查首页、筛选弹层、详情、设置、关于的配色与文字对比度。

---

## 六、已知限制

- 工坊列表、详情正文直连 `steamcommunity.com`；网络不可达时首页显示「无法加载工坊列表，请检查浏览网络后重试」+ 重试，详情回退到 `short_description`。
- 封面图缩略走 `images.steamusercontent.com` 的 `ima=fit` 参数（与原版相同）。
- 横屏下详情封面没有按原版限制到屏高 48%，可能偏大。
- `UIScreen.main` 亮度接口在 iOS 16+ 标记为弃用（仅告警，功能正常）。
- 本地库不识别封面缩略图；Scene / Web 两类没有本地运行时。
