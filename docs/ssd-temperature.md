# PEEK-39 · SSD 温度兼容（GitHub #4）

仅补充反馈中 Intel + OpenCore / VirtualSMC 环境的 SSD 温度。保持 CPU、GPU、风扇、面板文案、原有缓存和后台菜单栏轻量采样不变。

## 启用条件

- 仅在 x86_64 完整采样中，AppleSMC 与 IOHID 均未提供 SSD 温度时才考虑回退。Apple Silicon 原生构建不接入该路径。
- 首次需要回退时检查 IOPlatformExpertDevice 的 manufacturer 是否精确为 Acidanthera，且 I/O Registry 中存在 VirtualSMC 服务。判断结果在进程内复用。仅有 OpenCore、机型标识或缺少温度均不足以启用。
- 任一条件不满足或无法确认时，保留原结果，不枚举磁盘、不创建 SMART 客户端。原有读数一旦恢复，立即优先使用。

## 采样与降级

- 只读取明确标记为内置且支持 NVMe SMART 的设备，不假设 disk0。若有多个符合条件的设备，无法确定单行 SSD 应指向哪块盘，跳过读取。
- 通过系统 IOKit 的 SMARTReadData 只读复合温度，小端开尔文转摄氏，沿用 10–120°C 有效区间。无新权限、常驻连接、外部命令或定时器。
- 仅按需读取，每 30 秒至多尝试一次，失败也限频。读取失败或数据异常时返回空值，过期后允许重试。

## 验收

- Apple Silicon、原生 Intel、未知厂商或缺失 VirtualSMC 时，SMART 读取次数为零。现有温度显示和 CPU 单独采样行为不变。
- 目标机器上 SMC 与 IOHID 缺值时，318–320 K 应显示 45–47°C。外置盘、无可用设备、无法确认唯一设备或读取失败时仍显示原占位符。
- 实机检查面板反复开关、休眠唤醒后的读数与 CPU、GPU、风扇显示。缺少目标硬件时须单独注明未验证项。
