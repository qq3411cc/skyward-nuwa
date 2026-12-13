# Skyward for Xiaomi 13 Pro (nuwa)

小米 13 Pro（`nuwa`，本机系统 OS4.0.5.0.XPCCNXM，Android 17）可用的 Skyward recovery：**data 解密能用了**。

基于 [mariusarva/skyward-17series-src](https://github.com/mariusarva/skyward-17series-src) 的 **v0.6.1 完整源码树**（commit `687f8dec`，含 17 系列解密支持与 nuwa 等 22 个机型配置）编译。本仓库补丁 `patches/skyward-nuwa-extra.patch` 两段：把 `github.rs` 的 `LATEST` 改成**本仓库**的 `releases/latest`；安装脚本写 modem 分区前把 firmware 分区卸载并清掉分区级 RO 标志、装完恢复。nuwa 的设备配置（`devices/nuwa.toml`，含解密服务链、`[firmware] modem`、`[partitions] mounted`）由本仓库整体提供，CI 构建时覆盖上游那份旧写法。

## 这一版做了什么

上游把 `nuwa` 列在「施工中」，并明说「不会解密 data 分区」。原因是 `devices/nuwa.toml` 里一条解密要用的 `[[service]]` 都没有：skyward 的解密实现（`crates/skyward-crypto`）编在 `/system/bin/recovery` 里，但要把手机 vendor 分区自己的 keymint / gatekeeper / qseecomd 拉起来才有密钥可用。

本机核对到的支撑事实（OS4.0.5.0.XPCCNXM，Android 17）：

| # | 事实 | 判据 |
|---|---|---|
| 1 | 密钥服务是 `/vendor/bin/hw/android.hardware.security.keymint-service-qti`，注册 `IKeyMintDevice`、`IRemotelyProvisionedComponent`、`ISecureClock`、`ISharedSecret` 四条 | `service list` 的 65～68 项 |
| 2 | 凭据服务是**旧的 HIDL 1.0** 那一类：`/vendor/bin/hw/android.hardware.gatekeeper@1.0-service-qti` | `service list` 里只有框架的 `android.service.gatekeeper.IGateKeeperService`，HAL 在 hwservicemanager 里 |
| 3 | 因此必须先起 `hwservicemanager`，recovery 自己不带，用装机系统里的 `/system_ext/bin/hwservicemanager` | `ls /system_ext/bin/hwservicemanager` |
| 4 | keymint 的 TA 由 qseecomd 从 `/vendor/firmware_mnt/image` 加载，原厂 recovery 不挂 modem 分区 | `strings /vendor/lib64/libkeymasterdeviceutils.so` 里有 `/vendor/firmware_mnt/image` |
| 5 | 用户 secret 绑在 **secdis + gatekeeper** 上，不是 weaver：`/data/system_de/0/spblob/184413d7cdf608b9.secdis` + `.pwd`，没有 `.weaver` | `ls /data/system_de/0/spblob` |
| 6 | 本机没有 weaver HAL，也不需要 weaver 回退 | `ls /vendor/bin/hw | grep weaver` 为空 |

所以 `devices/nuwa.toml` 补了六条服务（顺序即启动顺序）：

```
post_boot → touch_report → touchsensor
          → qseecomd                       (ready: vendor.sys.listeners.registered)
          → keymint-service-qti            (ready: IKeyMintDevice/default)
          → hwservicemanager               (ready: hwservicemanager.ready)
          → gatekeeper@1.0-service-qti     (ready: gatekeeper@1.0::IGatekeeper/default)
          → boot@1.2-service               (ready: boot@1.2::IBootControl/default)
```

以及两条挂载配置：

- `[firmware] partition = "modem"` —— 把 modem 挂到 `/vendor/firmware_mnt`，qseecomd 才找得到 keymaster 的 TA
- `[partitions] mounted = ["persist"]` —— 不能回滚的密钥要用的文件在 persist（`/mnt/vendor/persist/keytemp/keyinfo.txt`、`tee_priv_key`）

其余沿用上游 `nuwa.toml`：屏幕 1440×3200 / 560、触摸 `fts_touch_spi` + `touch_report` + `touchsensor`、WLAN `qca_cld3_kiwi_v2`、振动 `qcom-haptics`。

## 下载与刷入

到 [Releases](../../releases) 下最新的 `.img` 与 `SHA256SUMS`，校验后：

```sh
fastboot devices
fastboot getvar current-slot                 # 本机是 a
fastboot flash recovery_a skyward-v<发布号>-nuwa-OS4.0.5.0.XPCCNXM.img
fastboot reboot
adb reboot recovery                          # 从系统进
```

Release 里同时挂一份 `.zip`（只含一个 `.img`）：那是恢复里「设置 → 版本更新」认的格式，
从恢复里直接更新就用它，不用电脑。

- 需要已解锁 BL
- 只动 recovery 分区，`boot` / `init_boot` / `vendor_boot` 不碰
- 出问题刷回原厂或第三方 recovery 即可恢复
- 原厂 recovery 镜像（本版打包所用的底座，OS3.0.312.0.WMBCNXM）的 SHA-256：`04431f150316d32fc5fd38ac8caf7e48ee271fa47cd23a28ad7e067e5fcde273`

## 校验

镜像由 CI 现编，`SHA256SUMS` 随 Release 一起发布。自己复现：

```sh
sha256sum -c SHA256SUMS
```

## 从源码重建

```sh
# 1) 取上游源码树（按 commit 钉死，见 upstream.json）
curl -L -o skyward.tar.gz https://codeload.github.com/mariusarva/skyward-17series-src/tar.gz/687f8dec6cb131bae981314b443e0f3995f88644
tar xzf skyward.tar.gz && cd skyward-17series-src-687f8dec6cb131bae981314b443e0f3995f88644

# 2) 打本仓库的补丁，并换成本仓库的设备配置
git init -q && git apply -p1 ../patches/skyward-nuwa-extra.patch
cp ../devices/nuwa.toml devices/nuwa.toml

# 3) 交叉编译（NDK r29 + cargo-ndk）
rustup target add aarch64-linux-android
cargo ndk -t arm64-v8a --platform 30 build --release -p skyward
RUSTFLAGS="-C target-feature=+crt-static" \
  cargo ndk -t arm64-v8a --platform 30 build --release -p skyward-system-init \
  --target-dir target/system-init
cargo build --release -p skyward-pack

# 4) 取原厂 recovery 并打包
target/release/skyward-pack stock --config devices/nuwa.toml --out stock/recovery.img
target/release/skyward-pack recovery \
  --stock stock/recovery.img \
  --binary target/aarch64-linux-android/release/skyward \
  --system-init target/system-init/aarch64-linux-android/release/system-init \
  --config devices/nuwa.toml \
  --font resources/fonts/MiSansVF.ttf \
  --mono resources/fonts/KirkMono-Regular.ttf \
  --mono-license resources/fonts/KirkMono-OFL.txt \
  --out skyward-nuwa.img
```

`skyward-pack stock` 直接从小米服务器上 `OS3.0.312.0.WMBCNXM` 的完整更新包里取 recovery 分区，只读这个分区所占的那 23 MB，并按 `devices/nuwa.toml` 的 `[stock] recovery` 核对 SHA-256。

`tools/payload_get.py` 是不依赖 Rust 的等价实现，用于只想把原厂 recovery 取下来的场合：

```sh
python3 tools/payload_get.py "<ota.zip 直链>" recovery recovery_stock.img \
  --sha256 04431f150316d32fc5fd38ac8caf7e48ee271fa47cd23a28ad7e067e5fcde273
```

## 上游更新了怎么办

代码 = **上游源码的某个 tag** + **本仓库的补丁**，钉死在 `upstream.json`：

```json
{
  "base": { "repository": "mariusarva/skyward-17series-src", "commit": "687f8dec…", "tarball_sha256": "" }
}
```

构建只读这个文件。`tarball_sha256` 留空：codeload 现场打包的 tar.gz 不是逐字节稳定的。

**自动**：`.github/workflows/sync-upstream.yml` 每天 04:00 查一次 kirklin/skyward 的最新 tag：

- 与钉的一样 → 结束
- 不一样 → 下新源码，`--dry-run` 试打本仓库补丁
  - 过得去 → 开 issue 提示改 pin 并出包（不自动改：跨版本常要人看一遍）
  - 有冲突 → 开 issue 把 `Hunk #N FAILED` 贴出来

**手动**：

```sh
scripts/sync-upstream.sh          # 查 kirklin 最新 tag，与钉的比
scripts/sync-upstream.sh v0.5.0   # 指定 tag 试打，报冲突位置
```

合完冲突后重出补丁的办法见 `docs/开发记录.md`。

## 版本号与「版本更新」

发布号（写进二进制的 `SKYWARD_RELEASE`）当前 `0.6.1`——代码就是 `skyward-17series-src` 的 v0.6.1 源码树 + 本仓库补丁。Release **只挂 zip**（更新器要的只含一个 img 的包），img 留在 workflow artifact 里。

恢复里点「版本更新」问的是 **`https://api.github.com/repos/qq3411cc/skyward-nuwa/releases/latest`**：

- 上游把地址写成 `github.rs` 的 `LATEST` 常量（`Task::CheckSkyward` 不带 `at`），`devices/nuwa.toml` 的 `[update] skyward` 不会被读；
- 本仓库补丁把那个常量改成 `qq3411cc/skyward-nuwa/releases/latest`；
- 资产名必须符合更新器的规则 `skyward-{tag}-{codename}-`，即 `skyward-v0.5.0-nuwa-OS4.0.5.0.XPCCNXM.zip`，Release tag 就是 `v0.5.0`。

`docs/update.json` 仍由 CI 改写，但已经没人读它，留着是为了上游哪天恢复「可配置更新源」时能直接接上。

## 用 GitHub Actions 构建

`.github/workflows/build.yml`：推 `main`、打 tag（`v*`）或手动触发，整份镜像在 GitHub 的机器上编出来，产出 `skyward-v<发布号>-nuwa-OS4.0.5.0.XPCCNXM.img`（+ 只含该 img 的 `.zip`）+ `SHA256SUMS`，挂到 `v<发布号>` 那个 Release。不需要任何 secret。

## 已知限制

- 只在 `nuwa` / OS4.0.5.0.XPCCNXM 上核对过配置，其他机型不要刷
- 本机 ROM 的 `/data` **没有加密**（fstab 无 `fileencryption`、无 `metadata_encryption`、`/data/misc/vold` 无 user_keys），所以 recovery 里不需要密码，直接挂上就能读写；加密的机器仍走 keymint + gatekeeper 那条路
- 底座是 OS3.0.312.0.WMBCNXM 的原厂 recovery ramdisk（公开可下载的最新一版），装机的系统版本与它不同没关系：recovery 挂的是装机系统的分区，版本是运行时从属性读出来的
- 没有 weaver，所以走的是 gatekeeper + keymint 那条路；`ro.special_edition` 为空的机型都适用
- 本机路由器的 DNS（192.168.50.1）不答 53，recovery 里没有 netd，所以 WLAN 的联网判定要公共 DNS 兜底（`223.5.5.5 / 119.29.29.29 / 8.8.8.8`），这一段已编进镜像
- 记住密码（锁屏与 WiFi）都是**明文**存在 `/metadata`（0600，root），恢复出厂会清
- 触摸面板驱动要几秒才起来，前几秒只能按键，之后自动恢复（等待窗口 10 秒）

## 许可

沿用上游 GPL-3.0。本仓库的设备配置、脚本与文档同样以 GPL-3.0 发布；补丁为本仓库自写（同样 GPL-3.0），镜像内含 AOSP recovery 组件与 Skyward，来源与修改见 `docs/开发记录.md`。
