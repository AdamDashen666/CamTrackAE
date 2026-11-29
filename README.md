# CamTrack AE

An iPhone / iPad camera-tracking recorder for After Effects: records video with ARKit world tracking
(up to 4K 30 fps, or HD at 60 fps), stores the camera pose and lens intrinsics of every frame, and writes an
After Effects script that rebuilds the shot as a composition with a keyed 3D camera, nulls and reference planes.
(中文说明见下方。)

---

# CamTrack AE（iPhone 摄像机跟踪 → After Effects）

用 iPhone / iPad 拍视频的同时，用 ARKit 逐帧记录摄像机的 3D 位置、朝向和镜头内参，
录完自动生成 After Effects 脚本：一键得到“视频 + 逐帧关键帧摄像机 + 空对象 + 平面参考层”的 3D 合成，直接做特效。

## 功能

- **录制格式**：列出本机 ARKit 支持的所有格式。4K（3840×2160）最高 **30 fps**；**60 fps** 需要选 1920×1440 / 1920×1080 等格式。
  这是 ARKit 在跟踪时的硬件限制，4K 60 fps 不能同时做 ARKit 跟踪。
- **帧率**：跟随格式（30 / 60 fps），或输出 24 / 25 / 48 / 50 fps：从 30 / 60 fps 的画面里按时间取最近的一帧，
  动作会有轻微的不均匀。不改相机本身的帧率：改了以后真机上 ARKit 报过“Required sensor failed”。
- **编码**：H.264 / HEVC / ProRes 422（Pro 机型）；可选 HDR 10-bit（HLG）；可录同期声。
- **相机控制**：录制时自动锁定曝光、白平衡、对焦（防闪烁、防焦距漂移）；可固定快门速度（1/48 ~ 1/1000）。
- **横竖屏**：按重力自动判断方向，竖屏画面在写入前无损旋转（不依赖旋转元数据），AE 里尺寸、方向都正确。
- **恒定帧率**：视频第 i 帧的时间严格是 i / fps，每一帧都对应一组摄像机数据；偶尔掉帧时用下一帧画面补齐，画面和位姿始终一致。
- **标记点**：准星对准表面后按标记按钮，在准星处放一个标记（导出为 AE 空对象，朝向镜头、竖直站立）。
- **相机出错时**：AR 会话失败会自动重启相机（第一次照原样，第二次关掉录音）；两次都不行就停下，显示原因、错误码和“重试”按钮。
- **平面检测**：地面/桌面/墙面导出为 AE 参考层（不渲染，可当阴影接收面的位置参考）。
- **LiDAR 网格**（有 LiDAR 的机型）：导出 `scene_mesh.obj`，可在 Blender / C4D 中做遮挡、投影。
- **导出**：素材在“文件”App →“我的 iPhone”→ CamTrack 里，也可以在 App 里“分享压缩包”（微信、QQ、网盘、隔空投送）。

## 导入 After Effects

1. 把素材文件夹（或解压后的压缩包）放到电脑上，保持文件在同一文件夹。
2. AE 菜单 **文件 › 脚本 › 运行脚本文件…**（File › Scripts › Run Script File…），选择 `<素材名>_AE.jsx`。
3. 得到同名合成：
   - `Plate`：视频（已按镜头主点做光心偏移校正）
   - `CamTrack Camera`：单节点摄像机，每帧都有 位置 / 方向（或 X/Y/Z 旋转）/ 缩放（Zoom）关键帧
   - `Null_xx`：拍摄时放的标记点
   - `PlaneH_xx` / `PlaneV_xx`：检测到的水平 / 竖直平面（参考层）
   - 跟踪受限的时间段有合成标记；合成快门角度按拍摄曝光时间设置
4. 把 3D 图层、文字、粒子、Element 3D 等放到空对象的位置（或设为它的子级），就会贴在实拍画面上。

脚本是纯 ASCII，全部属性用 match name 访问，中文版 / 英文版 AE 都能运行。

## 坐标约定（已在 After Effects 中实测验证）

- `camera.json`：ARKit 世界坐标（米，+Y 向上，重力对齐；原点是 AR 会话开始时手机的位置）。
  每帧：`m` = 4×4 列主序“相机→世界”矩阵，`k` = fx fy cx cy（像素，传感器原始方向），`e` = 曝光时间，`s` = 跟踪状态。
- AE：像素，+X 右、+Y 下、+Z 朝画面里；默认 1 米 = 100 像素，ARKit 原点放在合成中心。
- AE 图层旋转矩阵 R = Rx·Ry·Rz（先 Z 后 Y 再 X），方向（Orientation）在 X/Y/Z 旋转外层；
  单节点摄像机投影 u = W/2 + zoom·x/z。导出的 Zoom = 镜头焦距（像素）。

## 测试素材

设置 → 工具 →“生成测试素材”会生成两条程序合成的素材（横屏、竖屏）。在 AE 里运行它们的脚本后，
画面里的白色方块应与空对象完全重合——用来在没有手机的情况下检查整个流程。

## 构建

本仓库在 GitHub Actions（macOS）上用 XcodeGen 生成工程、跑单元测试和界面测试，并产出未签名 IPA：

```bash
bash scripts/ci-run.sh
```

产物下载到 `out/<run id>/`：`ios-app/CamTrackAE-unsigned.ipa`（自签后安装，如爱思助手 / Sideloadly），
`ios-screenshots/demo-takes/` 里是 CI 录制的测试素材。要求 iOS 16+、支持 ARKit 世界跟踪的设备（A12 及以上）。

## License

[MIT](LICENSE)
