# Photonicat 2 适配记录

## 现场核对

真机测试使用经确认可达的光影猫二代管理地址。管理界面通过 HTTP 和 HTTPS 9443 提供服务。HTTPS 使用设备自签名证书。以下为登录前的只读检查和实际响应。

| 方法与路径 | 现场响应 | 用途 |
|---|---|---|
| GET / | 302 至 /login?next=/ | 管理入口 |
| GET /login | 200，标题含 Photonicat 2 | HTML 表单、登录防伪字段 |
| GET /api/v1/dashboard.json | 401 JSON | 仪表盘 |
| GET /api/v1/modem/basic.json | 401 JSON | 基带与服务小区 |
| GET /api/v1/system/board.json | 401 JSON | 主板 |
| GET /api/v1/data_stats.json?network_type=mobile | 401 JSON | 蜂窝流量 |

页面引入 theme.js、Alpine 和 app.css。登录页表单向 /login 发送 POST 表单编码，包含 password、csrf_token、毫秒 dtt、next=/ 和 agree_tos=1。登录按钮旁提供设备条款链接，用户提交登录即表示同意。首次通过 HTTPS 登录默认勾选记住密码和自动登录，只有确认设备并完成登录后才会存入钥匙串。关闭记住密码时自动登录也关闭。网页的 remember_login=1 不随应用提交。CiFi 自主管理钥匙串及仅内存会话。

## 实现依据

以下登录后语义来自[厂商 API 说明](https://wiki.photonicat.cn/Photonicat_2_开发者_API)和[厂商公开管理程序](https://github.com/photonicat/pcat-manager-web/tree/af93fe22f70f0ea71680c8068fd62d63237d440c)。版本升级可能改变接口。登录成功由服务器重定向到站点根路径，再以仪表盘结果确认有效。登录页返回 200 可能是登录失败，不能当成功。状态写请求需当前会话的 X-CSRF-Token，取自已登录首页的 csrf-token meta。401 或重定向登录页时结束当前会话。

## 工程边界

原生 NSStatusItem 与 NSPopover 显示规范化 DeviceSnapshot，SwiftUI 设置中心不拼接接口。DeviceProvider 管理各设备协议及能力，DeviceMonitor 串行轮询，网络切换与睡眠清除过期请求。自动登录要求私网地址、已确认的证书 SHA-256 和钥匙串记录一致。HTTP 不能自动登录。关闭面板降低频率，用户主动刷新可提前请求。应用不写出后台页面、接口原文、序列号、Cookie 或密钥。

## 接口与字段

依据 [服务端路由](https://github.com/photonicat/pcat-manager-web/blob/af93fe22f70f0ea71680c8068fd62d63237d440c/app/pcat_manager_web.py)、[基带客户端](https://github.com/photonicat/pcat-manager-web/blob/af93fe22f70f0ea71680c8068fd62d63237d440c/app/pc_modem_client.py) 和 [管理页表单](https://github.com/photonicat/pcat-manager-web/blob/af93fe22f70f0ea71680c8068fd62d63237d440c/app/templates/modem.html)。只列应用消费的字段。不同固件、模块和 SIM 状态提供的信息可能不同。

| 请求 | 参数、响应及显示 |
|---|---|
| GET /login | 校验 Photonicat 2 标题、表单路径及密码输入字段，提取隐藏的 csrf_token，不跟随任意跳转 |
| POST /login | 表单见上文。HTTPS 连接必须与用户确认的证书一致。成功跳回根路径，使用同一临时会话 GET / 读取 csrf-token 标签 |
| GET /api/v1/dashboard.json | 默认完整对象。model 是名称，openwrt_version 是系统固件，firmware_version 为 MCU 版本。uptime 可为本地化字符串。connection 是链路类型，carrier、cell_tech、modem_mode 用于识别蜂窝网络，isp_name 表示运营商 |
| 同上，设备状态 | 电量优先取 charge_percent，缺失或超出 0–100 时回退到 battery_soc。电池填充由百分比决定，on_charging 只影响独立的闪电标记。board_temperature 是主板摄氏温度；wifi_clients_count 为 Wi-Fi 终端数，不把 DHCP 历史租约当在线人数。modem_signal_strength 为蜂窝百分比，按厂商 20、40、60、80 四个门槛映射为格数 |
| 同上，网络与速率 | wifi_interfaces 中可用 AP 的 ssid、local_wan_ip 或 wan_ip、wan_ipv6，及 down_speed、up_speed（字节/秒）。设备端已从计数器计算速度，无测速下载。显示局域网用户合计速率，不能推断单台 Mac 的用量 |
| GET /api/v1/lan_clients.json | 仅面板打开时读取，自动轮询最短间隔 5 秒。按 devices[].mac 去重，name 和 ip 为可选字段。只有 wifi 为 true 才计入 Wi-Fi 在线数。无租约的在线终端仍显示 MAC。其他租约单列，无法确认是否在线。 |
| GET /api/v1/wifi_clients.json | 兼容没有 LAN 表的固件，使用 devices 数组或文档中的 clients 数组。此接口只返回 Wi-Fi 关联终端，面板打开时自动查询最短间隔 10 秒，固件可能自行缓存 60 秒。明细读取失败时保留仪表盘数字，30 秒后自动重试。手动刷新会立即请求设备列表、流量和信号详情，结果取决于固件返回值。 |
| GET /api/v1/data_stats.json?network_type=mobile | today_used、month_used 为设备统计的蜂窝字节数。请求不能省略 network_type。只在面板、菜单栏流量或流量提醒需要时获取，自动刷新最小 30 秒间隔 |
| GET /api/v1/modem/basic.json | 自动刷新最小 20 秒间隔。modem_serving_info 包含技术、PCI 与 Cell ID；modem_network_info 提供制式及频段；modem_serving_quality 或 modem_cell_signal_details 按 SINR (dB)、RSRQ (dB)、RSRP (dBm) 读取。第四项可能是 SRXLEV，不能作 RSSI。cell_carrier_info 仅解析明确的活动载波。NSA 未提供两套读数时仅展示实际服务小区 |
| GET /api/v1/system/board.json | 可选。系统 model、release.version 作为补充。接口失败不阻断电量和信号显示 |
| GET /modem | 仅核对该固件界面是否引用模式写接口。没有对应表单时不提供模式控制 |
| POST /logout | 空 JSON 对象并沿用会话防伪头。退出时清除本地会话，离线时不能保证设备端注销 |

终端明细按[厂商列表实现](https://github.com/photonicat/pcat-manager-web/blob/af93fe22f70f0ea71680c8068fd62d63237d440c/app/app.py#L2683-L2705)和[旧固件接口](https://github.com/photonicat/pcat-manager-web/blob/af93fe22f70f0ea71680c8068fd62d63237d440c/app/app.py#L2777-L2828)解析。列表可用时，以去重后的实际关联数为准。设备名、IP、MAC 仅留在内存，不记录到日志和设置，也不向列表中的终端发送探测请求。

### 控制边界

- 重启使用 POST /system/reboot 和空 JSON 对象。仅当设备主页出现此操作、HTTPS 身份和 CSRF 都可用时才启用。status=ok 只代表已接收，重新连通后才报告重连。不会在超时时重复发送写请求。
- 模式切换使用 POST /api/v2/modem_advanced.json。仅提供设备已声明且可完整保留设置的选项。确认后重新读基带，modem_tech_pref 为 AUTO、LTE 或 NR5G，原样保留已校验的 modem_roam_pref、modem_usb_speed、modem_cpin 和所选两组频段 desired_lte_bands、desired_nr5g_bands。敏感配置只在此次操作内存中短暂使用，不打印或保存。写入成功后回读偏好；偏好不等于已经注册到某个制式。
- 未向真机发送控制 POST。网络接口整表写入会涉及 WAN、LAN、WLAN，且厂商逻辑会覆盖 sim 标志。关闭 WWAN 电源也影响其他业务。没有将以上行为当成移动数据开关。未将调制解调器复位当成重新拨号。未将自动切换称为 5G 优先。
- 目前无可靠映射的 RSSI、DNS、连接时长、会话流量以及缺失的 SA/NSA 或聚合信息自动隐藏。信号评价属于界面参考值，非运营商承诺。

## 安全与能耗

只接受私有 IPv4 地址，不接受外部主机、嵌入式账号或路径。自动模式只检查光影猫标准网关，非标准组网采用手动指定。初次 HTTPS 联系使用只限当前会话的叶证书锚，不更改系统证书信任；首次必须人工核对 SHA-256。重连先不带凭据获取登录页，只有地址、端口、设备标识和证书指纹满足预期才使用对应的本机钥匙串条目。拒绝跨源重定向、凭据和表单自动转发。HTTP 仅允许明确确认的单次明文登录，建议始终选择 HTTPS。

面板展开默认 2 秒、关闭默认 30 秒；不可达时按 5、10、20、40、80、160、300 秒退避。手动登录无本地倒计时，同一时间只提交一次，每次重新核对设备身份。自动重连保留退避，密码被拒绝时停止自动登录。取消钥匙串授权只暂停当前后台尝试，可立即手动登录或测试连接。设备自身返回的登录限制仍然有效。视图不驱动多份轮询。睡眠时取消读取并清除旧读数。唤醒和网络路径变化后，先检查管理地址。对同一地址优先复用已绑定证书的 HTTPS 会话；地址改变、证书不符或明确过期时不再复用。HTTP 连接不跨睡眠或路径变化保留。已登录的 HTTPS 读取短暂失败时，最多保留最近 45 秒内的信号、电量等读数至下一次重试，标注重试状态并清空网速、停用控制。连续失败时隐藏读数，按退避间隔重试读取。通知仅在用户开启的条件触发，持续条件至少 4 秒，断连与恢复至少 6 秒，通常冷却 10 分钟，充满提醒为 1 小时。设备或固件自己的缓存会限制实际数据分辨率。
