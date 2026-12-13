# aerial-tv-mitv

给 [pengchujin/aerial-tv](https://github.com/pengchujin/aerial-tv)(小米电视上的 tvOS 风格干净桌面)打的补丁工程:CI 自动拉**上游已发布的 release tag**、应用 `patches/` 里的补丁、编译 APK 并发布到 Releases。成品是把"开机拉起小米原生投屏服务"**直接编译进去的完整 Aerial**(包名不变 `app.orchard.tv`,替换安装),不是外挂。

## 背景

小米固件把投屏相关预装包默认设为禁用,只有 PatchWall 原生桌面的启动流程会把它们逐个 `pm enable` 并发广播 `com.xiaomi.milink.action.START_AIRKAN` 拉起 "Airkan TVBox Service"(MiTV4A/Android 6 上 adb 实测,见上游 issue [#1800](https://github.com/pengchujin/aerial-tv/issues/1800))。

在 MiTV4-ANSM0(Android 6)上实测出的完整机制:
1. 开机系统自启 PatchWall(它被固件钉为 HOME,它的桌面活动有签名权限 `HOME_STATE` 保护,只有 system_server 能启动)
2. PatchWall 启动约 11 秒后把 12 个预装包**重新禁用**(省内存优化;Aerial 守护 3 秒就把它盖住,但禁用照常发生)
3. 它的"重新启用 + 发广播"流程只在**它的活动被 resume 时**运行——被守护盖住就永远不会跑 → 包全程禁用,投屏不可用
4. 任意时刻打开一次原桌面即可触发流程;**8 秒的前台窗口就够**(流程触发后在后台自动补完,约 1 分钟内投屏服务全部起来,2026-12-13 实测)
5. 该固件的 shell 连 `pm enable` 都被拒(uid 2000 不能改 uid 1000 包的状态),所以 adb 解禁这条路走不通

**补丁内容**:
- **0001**:`BootReceiver` 每次开机检查投屏包,启用时发一次 `START_AIRKAN`(带 `FLAG_INCLUDE_STOPPED_PACKAGES`),按包是否存在做功能检测,非小米机器零动作
- **0002**:投屏包处于禁用态时(该固件每次开机如此),开机 20 秒后经上游守护的 `openStockLauncher` 打开原桌面(GLOBAL_ACTION_HOME 由系统执行,绕过 HOME_STATE 签名权限),同时盖上**全屏黑色遮罩**(`FLAG_NOT_FOCUSABLE`/`NOT_TOUCHABLE`,PatchWall 保持 resumed、流程照跑,用户只见黑屏)→ 轮询等包启用 → 等 10 秒让流程收尾 → 补发广播 → 先拉回 aerial 再撤遮罩(原桌面一帧不露)→ 全程零手动,代价是开机后黑屏约 30–60 秒

## CI 用法

- push(改 `patches/`、`scripts/`、`UPSTREAM_REF` 或 workflow 本身)或手动 `workflow_dispatch`(可填 `upstream_ref` 临时构建任意**已发布** tag)触发
- 基线版本钉在 `UPSTREAM_REF`;只认上游已发布的 release tag,`git ls-remote` 校验失败直接红灯,绝不编未验证代码
- 每次成功运行发 Release,tag `<上游版本>-castkick.<构建号>`,附 standard / guard 两个 APK
- 签名:secret `DEBUG_KEYSTORE_B64`(base64 的 keystore)写入 `~/.android/debug.keystore`,保证各版本签名一致、`adb install -r` 可升级

## 首次安装(替换官方 Aerial)

1. 电视 Aerial 控制中心备份配置(手机扫码导出)
2. `adb uninstall app.orchard.tv` — 与官方版签名不同,无法覆盖安装(配置清空,第 5 步扫码恢复)
3. 下载 Release 里和你已装 flavor 一致的 APK(控制中心诊断的版本号带 `-guard` 就是 guard 版,否则 standard),用上游安装脚本一并完成装机、授权、设为桌面:
   ```bash
   gh repo clone pengchujin/aerial-tv   # 只为拿 tools/install.sh
   TV=<电视IP> APK_FILE=aerial-2.29-standard-castkick.apk bash aerial-tv/tools/install.sh
   ```
4. 投屏包解禁:MiTV4-ANSM0 这类固件 **shell 的 `pm enable` 被拒**(SecurityException),不需要也不可行——补丁 0002 会自动闪现原桌面触发 PatchWall 的启用流程。其他固件若 shell 可用,可手动解禁一次:`adb shell pm enable com.duokan.airkan.tvbox com.xiaomi.mitv.smartshare com.xiaomi.miplay com.xiaomi.mi_connect_service`
5. 重启电视验证:开机约 30 秒后黑屏 ~30–60 秒(遮罩下的自动访问,原桌面不可见)、aerial 自动回前,约 1–2 分钟后手机直接投屏;控制中心扫码恢复配置

## 验证与排障

```bash
adb shell dumpsys activity services | grep -i airkan          # 投屏服务在不在(开机 1–2 分钟后应在)
adb shell pm list packages -d                                 # 禁用包清单(开机早期会有,闪现后应清空)
adb logcat -d | grep -E 'AerialDiag' | grep 'mitv airkan'     # 补丁每一步的日志(访问/启用/广播)
# 看本机 PatchWall 的实际配方(启用事件、广播):
adb shell logcat -d | grep -iE 'LaunchOtherAppsUtils|START_AIRKAN|Force stopping'
```

开机时序(MiTV4-ANSM0 实测):BOOT_COMPLETED → aerial 接管 → 约 20 秒后黑屏(遮罩下的自动访问,原桌面不可见)→ 约 1 分钟内 `mitv airkan: ... enabled ... ms into the visit` 出现 → aerial 自动回前 → 投屏可用。若日志停在 "still disabled after 180 s",按手动兜底进一次原桌面,并把 `logcat -d` 抓下来对照调整 `MitvAirkan.kt` 常量。

## 升级

- **装好的补丁版升级**:新 Release 的 APK → `unzip -p <apk> assets/aerial-dm/31.dm > 31.dm`(Android 8 及以下用 `28.dm`)→ `adb install-multiple -r <apk> 31.dm`(不要用 `install -r` 加 `compile -m speed`,会得到未编译的 verify)
- **跟上游新版**:上游发 release(如 `v2.30`)→ 改 `UPSTREAM_REF` 并 push → CI 出新包;补丁冲突时本地重做:
  ```bash
  gh repo clone pengchujin/aerial-tv /tmp/aerial-src -- --branch v2.30
  cd /tmp/aerial-src && git am <本仓库>/patches/0001-*.patch   # 冲突则解决后 git am --continue
  git format-patch HEAD~1 -o <本仓库>/patches/
  ```

## 已知限制

- 官方应用内"有新版本"更新会因签名不同而失败,忽略即可;更新走本仓库 Releases
- 广播配方取自 MiTV4A(Android 6)的实测日志;你固件上若投屏包名/动作不同,按上面排障命令对照修改
- 上游"不要做"约定已遵守:不停用、不卸载任何系统应用,`MitvAirkan` 只发广播、按功能检测,无第三方 SDK
