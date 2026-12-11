# Design: Flutter Client DPoP Signer & Cloud WebDAV Sync Closure

## Architecture & Protocol Alignment
后端 `DeviceProofVerifier` 校验规则：
1. JWT 中的 `dkh` 等于 `SHA-256(normalizedPublicKey)` 的小写十六进制；
2. 请求必须携带：
   - `X-Device-Public-Key`: Base64 编码的 X.509 SPKI DER EC P-256 公钥；
   - `X-Device-Timestamp`: 当前 Unix 秒时间戳（允许 ±60s）；
   - `X-Device-Nonce`: 每次请求唯一随机串（Redis 2 分钟防重放）；
   - `X-Device-Proof`: Base64 编码的 `SHA256withECDSA` DER 签名，签名原文为：
     `METHOD\nRAW_PATH\nTIMESTAMP\nNONCE\nJTI`（刷新接口使用 `sid`）。

## Key Generation & Encoding in Dart (`pointycastle`)
- 曲线：`ECCurve_secp256r1()`（NIST P-256）。
- 持久化：在 `AppDatabase` KV 表保存 `cloud_device_ec_keypair`（JSON 存 `d`、`x`、`y` 十六进制，避免外部文件权限差异）。
- SPKI 编码：固定 26 字节 P-256 SPKI 头部 + `0x04` + 32 字节大端 `X` + 32 字节大端 `Y` = 91 字节，直接 `base64Encode`，与 Java `KeyFactory.getInstance("EC").generatePublic(new X509EncodedKeySpec(...))` 完全兼容。
- 签名编码：对 `(r, s)` 执行标准 ASN.1 DER `SEQUENCE { INTEGER r, INTEGER s }` 编码并 `base64Encode`。

## Initialization Order
`main.dart` `_initServicesAsync()`：
1. `AppDatabase` / `AppSettings`
2. `CloudAuthService.instance.init()`（恢复 token 与 `isLoggedIn`）
3. `SyncManager.instance.init()`（检测到已登录时立即自动拉取云端 WebDAV 配置并同步）

## Compatibility
- 对历史上已登录但持有旧伪公钥 JWT 的设备：如拉取收到 401 设备证明错误，明确提示“设备证明已升级，请重新登录云端通行证”，避免静默失败。
