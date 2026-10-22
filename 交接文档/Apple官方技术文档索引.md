# Apple 官方技术文档索引（IFC Cam iOS 开发用）

整理与验证日期：2026-10-21（Kimi Work 会话逐条抓取 developer.apple.com 核实页面存在；标注「摘要已读」的条目同时取回了正文摘要）。
用途：供 iOS 完整版各阶段（F1–F4、完整版、上架）随时查取对应官方文档。`交接文档/胶片相机App可行性与交互评审.md` 中已引用的条目此处合并收录，并标注其支撑的既有决策。

## 1. 相机采集管线（F1 拍摄与可靠保存）

| 文档 | 链接 | 与本项目的关系 |
| --- | --- | --- |
| Capture setup（采集子系统总览，摘要已读） | https://developer.apple.com/documentation/avfoundation/capture-setup | session/input/output 架构总纲，Store/Capture 模块设计依据 |
| Capturing still and Live Photos（摘要已读） | https://developer.apple.com/documentation/avfoundation/capturing-still-and-live-photos | AVCapturePhotoOutput 拍照全流程；Live Photo 需在 pipeline 配置期开启，对应设计文档实况开关 |
| AVCaptureSession（摘要已读） | https://developer.apple.com/documentation/avfoundation/avcapturesession | 会话启停、preset 选择；启动修复与中断恢复的官方行为描述 |
| AVCapturePhotoOutput | https://developer.apple.com/documentation/avfoundation/avcapturephotooutput | 拍照输出口全部能力清单（HEIF/RAW/包围曝光/缩略图嵌入） |
| AVCam 示例工程 | https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app | 官方相机 App 参考实现，F1 搭建 Capture 模块时对照 |

## 2. 曝光、对焦与设备能力（F3 对焦和 EV；焦段显示）

| 文档 | 链接 | 与本项目的关系 |
| --- | --- | --- |
| setExposureModeCustom(duration:iso:) | https://developer.apple.com/documentation/avfoundation/avcapturedevice/setexposuremodecustom(duration:iso:completionhandler:) | 评审 §4.2 已引用：自定义曝光同时指定快门与 ISO，是「胶卷 ISO 作为风格参数」决策的依据 |
| exposureTargetBias | https://developer.apple.com/documentation/avfoundation/avcapturedevice/exposuretargetbias | 拍摄期 EV 补偿接口；与软件渲染 EV 分离的实现落点（迁移规则要求） |
| focusPointOfInterest | https://developer.apple.com/documentation/avfoundation/avcapturedevice/focuspointofinterest | F3 点按对焦；对焦动效（U4）背后的原生接口 |
| requestAccess(for:) | https://developer.apple.com/documentation/avfoundation/avcapturedevice/requestaccess(for:completionhandler:) | 相机/麦克风权限申请；评审 §7 要求按场景分次申请 |
| AVCaptureDevice.DeviceType | https://developer.apple.com/documentation/avfoundation/avcapturedevice/devicetype | 多摄虚拟设备（builtInTripleCamera 等）与焦段档位；评审 §4.5 要求按真实设备能力显示焦段 |

## 3. 相册读写与 Live Photo（F1 保存、完整版导入导出）

| 文档 | 链接 | 与本项目的关系 |
| --- | --- | --- |
| PHPhotoLibrary | https://developer.apple.com/documentation/photokit/phphotolibrary | 系统相册写入/变更请求入口 |
| PHAssetCreationRequest | https://developer.apple.com/documentation/photokit/phassetcreationrequest | 可靠保存原图/成片到系统相册；F1 写入一致性检查的官方 API |
| PHPickerViewController | https://developer.apple.com/documentation/photokit/phpickerviewcontroller | 导入优先走系统选图器（免全量相册权限），评审 §7 已定 |
| PHLivePhotoEditingContext | https://developer.apple.com/documentation/photokit/phlivephotoeditingcontext | 评审 §4.3 已引用：实况照片调色后仍需维持静图+视频配对 |
| WWDC21「Discover PhotoKit change tracking」 | https://developer.apple.com/videos/play/wwdc2021/10046/ | 评审 §7 已引用：本地标识不能当跨设备全局 ID，导出记录方案依据 |

## 4. 滤镜与色彩管线（F2 LUT、曲线、颗粒、光晕）

| 文档 | 链接 | 与本项目的关系 |
| --- | --- | --- |
| CIColorCube | https://developer.apple.com/documentation/coreimage/cicolorcube | 3D LUT 原生滤镜；`.cube` 需自行解析成 cubeData |
| CIColorCube cubeData | https://developer.apple.com/documentation/coreimage/cicolorcube/cubedata | 评审 §5.1 已引用：浮点 RGBA 排列、不直接读 `.cube` 文本 |
| Core Image 性能与线性处理（Archive 文档） | https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/CoreImaging/ci_performance/ci_performance.html | 评审 §5.2 已引用：EV 必须在线性空间处理；预览/成片共用管线配置的官方依据 |

## 5. 后台冲扫（F4 中断恢复与长任务）

| 文档 | 链接 | 与本项目的关系 |
| --- | --- | --- |
| Performing long-running tasks on iOS and iPadOS | https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados | 评审 §4.4 已引用：长任务边界、排队与取消 |
| BGContinuedProcessingTask（摘要已读，iOS 26+ Beta 标记） | https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtask | 评审 §4.4 已引用：前台发起、后台续跑；系统按进度上报淘汰任务，需实现 ProgressReporting；旧系统仍需前台队列回退 |

## 6. 增强入口（灵动岛 / 相机控制键，非首版必须）

| 文档 | 链接 | 与本项目的关系 |
| --- | --- | --- |
| Enhancing your app experience with the Camera Control | https://developer.apple.com/documentation/avfoundation/enhancing-your-app-experience-with-the-camera-control | 评审 §4.5 已引用：按硬件与系统版本启用，轻按对焦需单独验证 |
| Displaying live data with Live Activities（ActivityKit） | https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities | 评审 §4.5 已引用：仅用于有明确起止的任务（冲扫），不做跨日常显 |

## 7. 本地化（五语言原生接入）

| 文档 | 链接 | 与本项目的关系 |
| --- | --- | --- |
| Localizing and varying text with a string catalog（摘要已读） | https://developer.apple.com/documentation/xcode/localizing-and-varying-text-with-a-string-catalog | String Catalog 建五语言、复数变体、按设备变体、模拟器切语言测试；G3 原生键名映射的官方流程 |

## 8. 测试

| 文档 | 链接 | 与本项目的关系 |
| --- | --- | --- |
| Swift Testing（摘要已读） | https://developer.apple.com/documentation/testing | 状态机、算法、错误恢复的原生测试框架（迁移规则要求每个原生功能配测试） |

## 9. 隐私、内购与上架

| 文档 | 链接 | 与本项目的关系 |
| --- | --- | --- |
| Privacy manifest files | https://developer.apple.com/documentation/bundleresources/privacy-manifest-files | PrivacyInfo.xcprivacy 结构总说明，提交必备 |
| TN3183：required reason API 条目 | https://developer.apple.com/documentation/technotes/tn3183-adding-required-reason-api-entries-to-your-privacy-manifest | 文件时间戳/磁盘空间/用户默认等常用 API 的申报写法（本项目写文件、读磁盘空间会涉及） |
| TN3182：tracking 键 | https://developer.apple.com/documentation/technotes/tn3182-adding-privacy-tracking-keys-to-your-privacy-manifest | 若将来接统计/广告域名才需要；首版预期 NSPrivacyTracking=false |
| App Review Guidelines（§4.8 登录服务） | https://developer.apple.com/app-store/review/guidelines/#login-services | 评审 §8.1 已引用：自建账号不强制 Sign in with Apple |
| App Review 提交材料说明 | https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review | 评审 §8.3 已引用：第三方知识产权（胶卷包装）需授权材料；与包装三条红线联动 |
| 中国大陆佣金调整公告 | https://developer.apple.com/cn/news/?id=dadukodv | 评审 §8.2 已引用：2026-03-15 起大陆标准 25%／优惠 12%，云订阅定价测算依据 |
| StoreKit（摘要已读） | https://developer.apple.com/documentation/storekit | 未来云订阅/胶卷内购的框架总览；含 StoreKit Test 可本地测订阅 |
| CloudKit 账号变更与配额 | https://developer.apple.com/documentation/cloudkit/cksyncengineaccountchangetype/signin 、 https://developer.apple.com/documentation/cloudkit/ckerror/code/quotaexceeded | 评审 §6.4 已引用：iCloud 登录变更与配额错误处理 |

## 使用说明与边界

- developer.apple.com 文档页为 JS 渲染，抓取工具对部分页面只能取回标题与摘要（上表「摘要已读」为已取回正文的条目）；需要深读某页时可再单独抓取或在内置浏览器打开。
- 评审文档引用的结论性表述（如佣金比例、Live Photo 时长）以引用当时的页面为准；定价与审核条款属时效内容，提交前需重新核对。
- 本索引只收官方来源；OSM 瓦片政策、工信部备案等非 Apple 来源仍见评审文档原文。
