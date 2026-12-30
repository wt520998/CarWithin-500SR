# TTWplay 500SR 定制版（基于官方 CarWithin，当前跟进至官方 iOS 1.4.1 / Build 33）

- 包名：`com.ttwplay.app`（可覆盖安装旧版 TTWplay）
- 版本：1.4.5（Build 39）。版本规则：每次修改更新后版本号增加 0.0.5（1.3.0 → 1.3.5 → 1.4.0 → 1.4.5 …）
- 应用名：TTWplay（Bundle ID 改为 com.ttwplay.app，可与原 CarWithin 同时安装）
- 车型固定为「春风 500SR（星光白）」，颜色「星光白」，设置内不再提供车型/输出档位选择
- 首页改用三 Tab 玻璃风格仪表盘：显示设置 / WiFi 设置 / 设置
- 首页车辆卡片使用 500SR 车型图（`App/Support/vehicle-hero.png`，750×500 浅色背景整卡铺满）
- WiFi 设置 Tab 提供「读取当前 Wi-Fi 并填入预设名称」一键按钮（需要定位权限；Info.plist 已开启 `TDSWiFiNameDetection=YES`，并嵌入 `com.apple.developer.networking.wifi-info` 权限）
- 春风 500SR 的 PXC 保活/通用应答/对时处理已按 5.21 修复补丁并入源码
- 内置 MFi 身份（`App/BundledIdentity/`，不进 Git；CI 用 Secrets 写入）
- 1.1.0：补齐 TrollStore 可用签名权限（application-identifier / keychain-access-groups / wifi.manager-access）；AirPlay 身份与配对密钥在 Keychain 不可用时自动回退到 Application Support 保护文件，修复巨魔安装点击启动后立即「已停止」的问题

## 自动构建

推送 `main` 或在 Actions 里手动运行 `build-500sr` 工作流，产物为 `TTWplay-<版本>-unsigned.ipa`。

需要的仓库 Secrets（Base64）：
- `MFI_CERT_P7B_BASE64`
- `MFI_LEAF_CER_BASE64`
- `MFI_PRIVATE_X963_BASE64`

- 1.2.0：首页车辆图改回 1.0.0 的整卡铺满版本；首页年份改为 2026

- 1.3.0：本机 CarPlay 1.5 秒未收到控制连接时改用 127.0.0.1 重试；5 秒仍未连接时通过 MobileWiFi 请求断开 Wi-Fi 触发自动重连（复现“关开 Wi-Fi 就能连上”的恢复）；手机全屏强制横屏

- 1.3.5：跟进原项目 xmz28/CarWithin 1.3.0 的修复并保留 500SR 定制：后台/锁屏投屏停帧恢复、仪表断线自动重连（含春风 500SR 断线恢复优化）、PXC 车型锁屏冻结断联修复、浏览器兼容播放器缓冲边缘卡帧修复，并加入模拟仪表回归测试（InstrumentLab）。原项目新增的繁体中文/日语/意大利语界面未并入（定制版保持中文界面）

- 1.4.0：跟进原项目 xmz28/CarWithin iOS 1.4.0（Build 32，提交 e5d6dc5）并保留 500SR 定制：新增投屏模式（兼容模式 GPS 数字仪表/动态测试画面、混合模式实验分屏，iOS 27.4 自动兼容；iOS 16.3 默认仍 CarPlay）、通话/音频中断投屏恢复、仪表监听失效（-65569）自动恢复（含 500SR）、浏览器短地址 c.local 与端口迁移、反馈一键导出日志。500SR 的 PXC 对时/通用应答（standardHeartbeat）与固定车型、三 Tab 首页、TTWplay 名称/Bundle ID 均保留；繁中/日语/意大利语界面未并入（保持中文）。上游同期的 Android 1.4.1 与赞赏名单更新未并入。

- 1.4.5：跟进原项目 xmz28/CarWithin iOS 1.4.1（Build 33，提交 84cc007）并保留 500SR 定制：设置首页按用途分组（连接与设备/投屏与显示/后台与自动化/车辆与配件/帮助与支持）、随车自动化（出画后自动锁屏、断电 5/10/30/60 秒后停止投屏）、快捷指令「停止 CarPlay」后台执行、浏览器 HTTP 80 端口占用时尝试备用端口、反馈日志阶段记录整理。固定 500SR 星光白、三 Tab 首页、Wi-Fi 预设读取、TTWplay 名称/Bundle ID 均保留；上游设置里的「当前输出/车型预设」切换行未并入（定制版固定车型），繁中/日语/意大利语界面未并入（保持中文）。
