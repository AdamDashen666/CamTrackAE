# Important

## 用户偏好
- 用户用中文交流，Windows 电脑，无 Mac。编译、测试、打包走 GitHub Actions（apple-build 模板）；仓库公开；交付未签名 IPA，用户自签。

## 已验证的事实
- AE 约定（在 AE 里用 toComp()/toWorldVec() 实测，误差 1e-13）：R = Rx·Ry·Rz（先 Z 后 Y 再 X），AE 坐标 X 右 Y 下 Z 朝画面里；
  Orientation 在 X/Y/Z 旋转外层（R = O·Rot）；单节点摄像机投影 u = W/2 + zoom·x/z，v = H/2 + zoom·y/z。
- ARKit 跟踪时 4K 最高 30fps，60fps 只有 HD 格式。

## 约定与坑
- project.yml 的 target/scheme 名（App-iOS、AppTests-iOS、AppUITests-iOS）被 workflow 写死。
- 生成的 .jsx 必须保持 ES3、纯 ASCII、用 match name（用户的 AE 是中文版，显示名不同）。
- `INFOPLIST_KEY_UIFileSharingEnabled` / `INFOPLIST_KEY_LSSupportsOpeningDocumentsInPlace` 不会写进生成的 Info.plist；
  这类键放 `Config/Info-iOS.plist`（INFOPLIST_FILE，与生成的 Info.plist 合并），InfoPlistTests 会检查。
- CI 偶发：UI 测试启动时 xcodebuild 被 SIGKILL（exit 137，“Failed to send signal 19”），`gh run rerun <id> --failed` 即可。
- Debug 构建里逐像素的 Swift 循环极慢（模拟器上 640×480×60 帧要 40 秒）；测试素材渲染要整段 memset。
- CI 模拟器很忙时编码器启动能卡十几秒：离线写入（realTime=false）必须一直等 isReadyForMoreMediaData，不能按超时丢帧。
- 不要改 ARKit 相机的帧时长（configurableCaptureDeviceForPrimaryCamera 的 activeVideoMin/MaxFrameDuration）：这么做的版本
  在真机上一启动就报 “Required sensor failed”（ARKit 102；去掉后待真机确认）。曝光、白平衡、对焦可以改。
  非原生帧率由 TakeRecorder 从更快的原生帧里按时间取最近的帧。
- ARKit 出错的具体硬件在 NSUnderlyingErrorKey 里：CMErrorDomain = 运动传感器，AVFoundationErrorDomain = 相机或麦克风。
  拍摄页会显示整条错误码，用户截图就能看出来。
- 对正在运行的 ARSession 直接 run 新配置（换画面格式等），在用户 iPhone 上每次都报一次 “Required sensor failed”，
  而停掉的会话重新 run 正常：所以 `runSession` 先 pause，0.4 秒后再 run（连续改设置只启动一次）。

## 拍摄页性能（用户真机反馈“超级卡”后改的）
- 整个拍摄页观察 ARCaptureController，它的任何 @Published 变化都会重算整页。每秒变很多次的值（准星、位置、点数、
  扫描和录制进度）放在 `LiveReadout`，只让显示它们的小视图观察；赋值前比较屏幕上显示的值，没变就不发布。
- 实时 AR 画面不要加 SwiftUI 的 clipShape / shadow（每帧多一次全屏离屏渲染）：小窗圆角用 view.layer.cornerRadius，
  阴影画在背后的形状上。ARSCNView 不开 rendersContinuously，帧率跟画面格式。

## SwiftUI / SceneKit 的坑（都在 CI 上踩过）
- body 里不要读 UIKit 布局状态（例如 `UIWindow.safeAreaInsets`）：会出 “AttributeGraph: cycle detected”，
  之后那个视图不再更新（状态、旋转、发布的数据都不生效）。CI 的 `ios-logs/*-stdout.log` 里能搜到这句。
  `GeometryReader` 加了 `.ignoresSafeArea()` 后 `safeAreaInsets` 是 0；拍摄页用屏幕长宽比判断刘海/灵动岛。
- iOS 26 的 `glassEffect`：加在 Button 的 label 里面、或者放在 ScrollView 里时，按钮收不到点按（点按穿透到下层视图）。
  玻璃加在按钮外层的容器上；ScrollView 里的按钮用普通半透明底。
- SwiftUI 的 `VideoPlayer` 会吞掉叠在它上面的按钮点按，详情页用 AVPlayerLayer 自己做播放面（`PlayerSurface`）。
- SceneKit 在线性空间混合，半透明的白色叠加会比设计亮很多：用 `Palette.linearAlpha` / `Palette.white` 换算透明度。
- SCNView 默认把场景里每个节点都列成无障碍元素（层级 dump 里的 `marker:Null_01`、`label`…），XCUITest 的每次查询都要遍历：
  几个 3D 视图同时挂着时，一次查询能卡几分钟。所有 SCNView 都设 `isAccessibilityElement = true`，整体当一个元素。
- CI 上两台模拟器并行跑界面测试，很忙时 XCUITest 读一次界面要好几秒（录屏里 App 早已更新）：等待一律给 20 秒，不要写 5 秒。
- CI 机器渲染慢的日子里，3D 视图 60 fps + 4× 多重采样会让 XCUITest 查询超时（kAXErrorServerNotFound、
  “Timed out while evaluating UI query”），单元测试却正常：UI_TESTING 下 `Scene3DController` 降到 15 fps、不开多重采样。
- UI 测试失败时：失败原因在 `ios-logs/test-failures.txt`（workflow 从 xcresult 取出）；`ios-screenshots/test-attachments/`
  里有界面层级 dump 和整段录屏 mp4（用 ffmpeg 抽帧拼图看），`manifest.json` 对应到每个测试。
- 模拟器没有 ARKit：`ARCaptureController` 自动进入演示模式（`SimulatedRoom`），界面测试靠它截拍摄页、3D 和扫描。
