# Agent handoff — CamTrack AE

## 目标
iPhone/iPad App：ARKit 世界跟踪 + 录视频（最高 4K30 / HD60），逐帧记录摄像机位姿和内参，
生成 After Effects 导入脚本（合成 + 逐帧关键帧摄像机 + 空对象 + 平面参考层）。Windows 上开发，GitHub Actions 构建（apple-build 模板）。

## 关键文件
- `App/Sources/Capture/ARCaptureController.swift`：AR 会话（delegateQueue 是后台串行队列）、录制状态机、标记点。
- `App/Sources/Capture/TakeRecorder.swift`：AVAssetWriter，恒定帧率时间轴（帧 i 在 i/fps；掉帧用下一帧补，位姿跟着画面）、音频重定时、收尾写 camera.json/summary.json/jsx/README。
- `App/Sources/Capture/PixelRotator.swift`：vImage 按平面无损旋转 NV12/10-bit，竖屏视频写成正向（不用旋转元数据）。
- `App/Sources/Math/AEMath.swift`：ARKit↔AE 坐标换算、AE 欧拉分解（R = Rx·Ry·Rz）、方向/内参旋转。
- `App/Sources/Export/AETrack.swift` + `AEScriptBuilder.swift`：AE 数值和 ES3 脚本（纯 ASCII、match name）。
- `App/Sources/Demo/DemoTakeGenerator.swift`：合成测试素材（已知相机路径 + 白方块），UI 测试和 AE 校验都用它。
- `Tests/AEScriptTests.swift`：在 JavaScriptCore 里用 mock AE 对象模型跑生成的脚本，逐帧校验投影误差 < 0.02 px。

## 约定
- 只做 iOS（macOS job/target 已删）。部署目标 iOS 16（需要 ARKit 6 的 4K 格式和 configurableCaptureDevice）。
- Swift 5 语言模式，不用 @MainActor 标注；UI 状态在主线程，ARKit 回调在 arQueue。
- 模拟器没有 ARKit：UI_TESTING=1 时自动生成两条测试素材供界面测试。

## 状态
- 代码已写完，正在跑第一次 CI。真机功能（ARKit 录制、帧率锁定、LiDAR）只能用户在真机上验证。
