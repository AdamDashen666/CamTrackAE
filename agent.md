# Agent handoff — CamTrack AE

## 目标
iPhone/iPad App：ARKit 世界跟踪 + 录视频（最高 4K30 / HD60），逐帧记录摄像机位姿和内参，
生成 After Effects 导入脚本（合成 + 逐帧关键帧摄像机 + 空对象 + 平面参考层 + 可选场景网格）。Windows 上开发，GitHub Actions 构建（apple-build 模板）。

## 关键文件
- `App/Sources/Capture/ARCaptureController.swift`：AR 会话（delegateQueue 是后台串行队列 arQueue）、录制状态机、准星射线检测（0.1 s 一次）、
  标记（只用按钮放在准星处，可撤销/清除）、跟踪点按 identifier 累积、扫描状态机、给 3D 视图喂数据（`scene3D`）。
  没有 ARKit（模拟器）时 `startSimulation()` 用 `Demo/SimulatedRoom.swift` 的演示房间，录制禁用，其他都能点。
  会话失败时按 `SessionFailure.swift` 的 `SessionRecoveryPolicy` 自动重启（照原样且关手动快门 → 关录音 → 停下，显示原因、
  错误链和“重试”）；模拟器里环境变量 `SIMULATE_SESSION_FAILURE=1` 直接显示停下的状态（UI 测试用）。
  改配置时 `runSession` 先 pause 再 run（`isSwitching`）。高频显示值在 `LiveReadout.swift`（见 important.md 的性能一节）。
- `App/Sources/Capture/TakeRecorder.swift`：AVAssetWriter，恒定帧率时间轴（帧 i 在 i/fps；相机比时间轴快时每格取时间最近的
  一帧（`slot(elapsed:fps:nativeFPS:)`），掉帧用下一帧补，位姿跟着画面）、
  逐帧跟踪状态的游程（HUD 跟踪条）、收尾写 camera.json/summary.json/jsx/README/points.ply/scene_mesh.obj。
- `App/Sources/Capture/SceneVisualizer.swift`：实时画面上的平面网格、标记（固定屏幕大小）和可选跟踪点。
- `App/Sources/Scene3D/`：`Scene3DModel`（线程安全的 3D 数据，按版本号增量更新）、`Scene3DController`（SceneKit 渲染 +
  跟随/俯视/自由三种视角和过渡；“跟随”用手机位姿+内参，和主画面同一取景）、`SceneGeometry`（点/线/面/标记/视锥/轨迹）、
  `TakeReplay`（素材详情的 3D 回看）。
- `App/Sources/UI/`：`CaptureScreen`（布局，按 Demo 的尺寸摆放）、`CaptureControls`（HUD、两侧按钮栏、准星、图例、提示）、
  `CaptureSettingsPanel`（拍摄设置面板）、`Theme`（颜色、字体、Liquid Glass 修饰符：iOS 26 用 `glassEffect`，旧系统用磨砂）、
  `TakesLibraryView`、`TakeDetailView`。
- `App/Sources/Math/AEMath.swift`：ARKit↔AE 坐标换算、AE 欧拉分解（R = Rx·Ry·Rz）、方向/内参旋转。
- `App/Sources/Export/AETrack.swift` + `AEScriptBuilder.swift`：AE 数值和 ES3 脚本（纯 ASCII、match name）；`PointCloudIO` 读写 PLY/OBJ。
- `App/Sources/Demo/DemoTakeGenerator.swift`：合成测试素材（已知相机路径 + 白方块 + 跟踪点），UI 测试和 AE 校验都用它。
- `Tests/AEScriptTests.swift`：在 JavaScriptCore 里用 mock AE 对象模型跑生成的脚本，逐帧校验投影误差 < 0.02 px。
  `Tests/SceneDataTests.swift`：旧设置兼容解码、PLY/OBJ、跟踪条、跟随视角投影与画面逐像素一致、AE 网格导入。
- `UITests/CamTrackUITests.swift`：竖屏/横屏拍摄页、设置面板、3D 三种视角、扫描流程、素材库/详情/重新生成脚本，各步截图。
- `tools/ae-verify-demo.jsx`：在真实 AE 里校验测试素材（sampleImage 读空对象位置的亮度）。

## 约定
- 只做 iOS。部署目标 iOS 16；用 Xcode 26 SDK 编译，iOS 26 API（Liquid Glass）一律 `#available(iOS 26.0, *)`。
- Swift 5 语言模式，不用 @MainActor 标注；UI 状态在主线程，ARKit 回调在 arQueue，3D 场景在 SceneKit 渲染线程更新。
- 设置（CaptureSettings/AEExportOptions）是手写 `init(from:)` + `decodeIfPresent`：加字段不会让旧设置解码失败。
- 扫描只在 3D 视图里：LiDAR 机型开 `sceneReconstruction = .mesh`，结束时把网格拷到内存并关掉重建；
  `session.run` 从不带 `.resetTracking`，扫描、标记和之后录的素材在同一坐标系。
- UI 测试按 accessibilityIdentifier 找控件（`UITests/CamTrackUITests.swift`），改控件的 identifier 要同步改测试。
- 不改 ARKit 相机的帧率（见 important.md）；非原生帧率选该分辨率最快的格式，由录制时间轴抽帧。

## 状态
- 新界面（按用户确认的 HTML Demo 第四版）已实现并交付。
- 真机第一次反馈（灵动岛 iPhone）：一启动就“跟踪不可用 / AR 会话出错：Required sensor failed.”，当时选 720p 30 fps
  （该格式原生 60 fps；旧版不管什么格式，启动 0.8 秒后都会锁一次相机帧时长，用户说所有格式都出错）。已改（commit 46f0555）：
  不再改帧时长；会话失败自动重启，停下时显示错误链。之后用户已能正常使用（启动不再报错）。
- 真机第二次反馈：每次改画质都先报错一次再自动恢复；整体非常卡。已改：改配置先 pause 再 run；拍摄页性能（LiveReadout、
  去掉实时画面的离屏渲染、AR 视图按格式帧率绘制、平面和点云重建限频、剩余空间查询移出主线程、3D 视图 30 fps）。
  CI 全部通过（run 46226408472，commit e6d0a99；模拟器里界面测试也比之前快 30%～60%），新 IPA 已交付。
  **等用户装新版确认卡顿是否改善**；仍卡的话下一步考虑 Liquid Glass 用 GlassEffectContainer、默认格式从 4K 改为 1440p。
- 未验证（需要真机）：ARKit 录制、24/25/48/50 抽帧的观感、曝光锁定、音频同步、扫描（网格、覆盖率、扫描后关重建是否卡顿、
  4K 格式下能否开重建）、准星射线检测和平面分类名、AE 2024+ 导入 OBJ 网格的位置和比例（脚本假设 1 单位 = 1 像素，Orientation 180,0,0）。

## 可能的后续
- 真机反馈后修问题；可选：Blender/Nuke 导出、录制中锁定界面旋转。
