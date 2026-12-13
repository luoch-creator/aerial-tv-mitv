# aerial-tv-mitv

给 [pengchujin/aerial-tv](https://github.com/pengchujin/aerial-tv)(小米电视上的 tvOS 风格干净桌面)打的补丁工程:CI 自动拉**上游已发布的 release tag**、应用 `patches/` 里的补丁、编译 APK 并发布到 Releases。成品是把"开机拉起小米原生投屏服务"**直接编译进去的完整 Aerial**(包名不变 `app.orchard.tv`,替换安装),不是外挂。

## 背景

小米固件把投屏相关预装包默认设为禁用(`enabled=2`),只有 PatchWall 原生桌面开机时才逐个 `pm enable`,再发私有广播 `com.xiaomi.milink.action.START_AIRKAN` 拉起 "Airkan TVBox Service"(MiTV4A/Android 6 上 adb 实测,见上游 issue [#1800](https://github.com/pengchujin/aerial-tv/issues/1800))。Aerial 当桌面后 PatchWall 不再运行 → 每次开机必须进一次原桌面才能投屏。

**补丁 0001**:`BootReceiver` 每次开机向 `com.duokan.airkan.tvbox` 发一次 `START_AIRKAN`(带 `FLAG_INCLUDE_STOPPED_PACKAGES`,因为 enable 后的包处于 stopped 状态),按包是否存在做功能检测,非小米机器零动作。`pm enable` 需要 shell 权限,App 做不了——所以解禁投屏包要 adb 做一次(见下),补丁负责之后每次开机把服务拉起来。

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
4. 一次性解禁投屏包(这步补丁做不了,必须 adb):
   ```bash
   adb shell pm enable com.duokan.airkan.tvbox
   adb shell pm enable com.xiaomi.mitv.smartshare
   adb shell pm enable com.xiaomi.miplay
   adb shell pm enable com.xiaomi.mi_connect_service
   ```
5. 重启电视验证:全程不进原桌面,手机直接投屏;控制中心扫码恢复配置

## 验证与排障

```bash
adb shell dumpsys activity services | grep -i airkan          # 投屏服务在不在
adb shell pm list packages -d                                 # 禁用包有没有被系统改回去
adb logcat | grep -E 'AerialDiag' | grep 'mitv airkan'        # 补丁是否发了广播
# 拉不起来时,进一次原桌面后看本机 PatchWall 的实际配方,改 MitvAirkan.kt 常量:
adb shell logcat -d | grep -iE 'LaunchOtherAppsUtils|START_AIRKAN'
```

若 `pm list packages -d` 里投屏包重启后被改回禁用,则 App 侧无解(需要 shell),每次开机后得重新 adb enable;此时建议兜底:PatchWall 留作默认桌面 + 系统屏保设为 Aerial、超时调短——开机 PatchWall 自己拉好投屏,闲置自动进航拍。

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
