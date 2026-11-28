# Important

## 用户偏好
- 用户用中文交流，Windows 电脑，无 Mac。编译、测试、打包走 GitHub Actions（apple-build 模板）；仓库公开；交付未签名 IPA，用户自签。

## 已验证的事实
- AE 约定（在 AE 里用 toComp()/toWorldVec() 实测，误差 1e-13）：R = Rx·Ry·Rz（先 Z 后 Y 再 X），AE 坐标 X 右 Y 下 Z 朝画面里；
  Orientation 在 X/Y/Z 旋转外层（R = O·Rot）；单节点摄像机投影 u = W/2 + zoom·x/z，v = H/2 + zoom·y/z。
- ARKit 跟踪时 4K 最高 30fps，60fps 只有 HD 格式；24/25/48/50fps 靠锁定 configurableCaptureDeviceForPrimaryCamera 的帧时长。

## 约定与坑
- project.yml 的 target/scheme 名（App-iOS、AppTests-iOS、AppUITests-iOS）被 workflow 写死。
- 生成的 .jsx 必须保持 ES3、纯 ASCII、用 match name（中文版 AE 的显示名不同）。
