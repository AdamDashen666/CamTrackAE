# Important

## 用户偏好
- 用户用中文交流，Windows 电脑，无 Mac。编译、测试、打包走 GitHub Actions（apple-build 模板）；仓库公开；交付未签名 IPA，用户自签。

## 已验证的事实
- AE 约定（在 AE 里用 toComp()/toWorldVec() 实测，误差 1e-13）：R = Rx·Ry·Rz（先 Z 后 Y 再 X），AE 坐标 X 右 Y 下 Z 朝画面里；
  Orientation 在 X/Y/Z 旋转外层（R = O·Rot）；单节点摄像机投影 u = W/2 + zoom·x/z，v = H/2 + zoom·y/z。
- ARKit 跟踪时 4K 最高 30fps，60fps 只有 HD 格式；24/25/48/50fps 靠锁定 configurableCaptureDeviceForPrimaryCamera 的帧时长。

## 约定与坑
- project.yml 的 target/scheme 名（App-iOS、AppTests-iOS、AppUITests-iOS）被 workflow 写死。
- 生成的 .jsx 必须保持 ES3、纯 ASCII、用 match name（用户的 AE 是中文版，显示名不同）。
- `INFOPLIST_KEY_UIFileSharingEnabled` / `INFOPLIST_KEY_LSSupportsOpeningDocumentsInPlace` 不会写进生成的 Info.plist；
  这类键放 `Config/Info-iOS.plist`（INFOPLIST_FILE，与生成的 Info.plist 合并），InfoPlistTests 会检查。
- CI 偶发：UI 测试启动时 xcodebuild 被 SIGKILL（exit 137，“Failed to send signal 19”），`gh run rerun <id> --failed` 即可。
- Debug 构建里逐像素的 Swift 循环极慢（模拟器上 640×480×60 帧要 40 秒）；测试素材渲染要整段 memset。
- CI 模拟器很忙时编码器启动能卡十几秒：离线写入（realTime=false）必须一直等 isReadyForMoreMediaData，不能按超时丢帧。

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
- UI 测试失败时：失败原因在 `ios-logs/test-failures.txt`（workflow 从 xcresult 取出）；`ios-screenshots/test-attachments/`
  里有界面层级 dump 和整段录屏 mp4（用 ffmpeg 抽帧拼图看），`manifest.json` 对应到每个测试。
- 模拟器没有 ARKit：`ARCaptureController` 自动进入演示模式（`SimulatedRoom`），界面测试靠它截拍摄页、3D 和扫描。
