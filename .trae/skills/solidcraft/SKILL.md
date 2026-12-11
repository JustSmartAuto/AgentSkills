---
name: "solidcraft"
description: "Drive SolidCraft CAD via its MCP server (uvx solidcraft mcp) to build parametric 3D models, then save .sc and export STEP/STL. Invoke when asked to create or edit CAD/机台/3D models with SolidCraft, or when solidcraft tools are unavailable."
---

# SolidCraft MCP 建模

用 SolidCraft 的 MCP 服务器做 CAD 建模，产物为原生 `.sc` 设计文件 + STEP/STL 导出。官方文档：<https://docs.solidcraft.io/guide/mcp.html>。

## 1. 接入方式

### Trae 项目级 MCP

在**项目根目录** `.trae/mcp.json` 写：

```json
{
  "mcpServers": {
    "solidcraft": { "command": "uvx", "args": ["solidcraft", "mcp"] }
  }
}
```

- 需要在「设置 > MCP」启用项目级 MCP，并**新开会话**后工具才会出现。
- 本机已装 `uv`/`uvx`（`C:\Program Files\uv\uvx.exe`）；首次运行会下载 131 MB 的 `solidcraft-cli` 到 `%LOCALAPPDATA%\solidcraft\cli\<版本>`，只需一次。
- 已验证版本：solidcraft-cli 0.59.0（Windows）。

### 模式选择

| 模式 | 命令 | 用途 |
|---|---|---|
| Auto（默认） | `uvx solidcraft mcp` | 有桌面端则桥接；没有则先用 headless，可升级到桌面 |
| Headless | `uvx solidcraft mcp --headless` | 纯脚本/自动化，无 GUI |
| Bridged | `solidcraft mcp --connect 127.0.0.1:27878` | 在桌面窗口里实时看建模过程 |

桌面端「Preferences → Assistant → Agents through MCP → Let AI agents connect」打开后，默认监听 `127.0.0.1:27878`。

## 2. 工具集（MCP 工具名）

`find_commands` / `list_commands`、`call_command`、`batch`、`inspect_design`、`measure`、`body_topology`、`pending`、`skill_reference`。

- 执行建模一律 `call_command {id, params}`；批量用 `batch {commands:[{command,params}], dry_run?}`。
- 命令清单很大（1132 条），先用 `find_commands` 或 `list_commands` 查 id 与参数。
- 常用 id：
  - 新建/保存：`file.new`、`file.save_as`（写 `.sc`）、`file.export_step`、`file.export_stl`、`file.export_3mf`
  - 实体：`solid.box`、`solid.cylinder`、`solid.extrude`、`solid.combine`（join/cut/intersect）、`solid.move`、`solid.pattern.rectangular`
  - 草图：`sketch.create` → `sketch.line/circle/...` → `sketch.finish` → `solid.extrude`
  - 结构：`component.create`、`component.activate`、`component.from_bodies`、`assembly.bom`
  - 检验：`measure`、`inspect_design`（`bodies:"names"` 快速取实体名）

`solid.box` 关键参数：`length`(X) / `width`(Y) / `height`(Z)、`corner`（最小角）或 `center`、`operation: new|join|cut|intersect|new_component`、`body_name`（实体名，可用中文）。
`solid.cylinder`：`radius`（或 `diameter`）、`height`、`base`（底面圆心）、`axis: X|Y|Z`。

## 3. 无 MCP 工具时的直连方式（已验证）

Trae 会话里没有 solidcraft 工具时，用 Python 直接说 MCP stdio 协议（JSON-RPC 每行一条），不必装 `mcp` SDK：

```python
import json, subprocess

CAD_DIR = r"D:\...\cad_drawing"
CMD = ["uvx", "solidcraft", "mcp", "--headless", "--structured",
       "--allow-path", CAD_DIR, "--require-allow-path"]
p = subprocess.Popen(CMD, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                     stderr=subprocess.PIPE, text=True, encoding="utf-8", bufsize=1)
_id = [0]

def send(method, params=None, notify=False):
    msg = {"jsonrpc": "2.0", "method": method}
    if not notify:
        _id[0] += 1; msg["id"] = _id[0]
    if params is not None: msg["params"] = params
    p.stdin.write(json.dumps(msg, ensure_ascii=False) + "\n"); p.stdin.flush()
    return _id[0] if not notify else None

def recv(want):
    while True:
        line = p.stdout.readline()
        if not line: raise RuntimeError("closed: " + p.stderr.read())
        m = json.loads(line)
        if m.get("id") == want: return m

def call(method, params=None): return recv(send(method, params))

def tool(name, args):
    r = call("tools/call", {"name": name, "arguments": args})
    if "error" in r: raise RuntimeError(json.dumps(r["error"], ensure_ascii=False))
    res = r.get("result", {})
    txt = "\n".join(c.get("text","") for c in res.get("content",[]) if c.get("type")=="text")
    if res.get("isError"): raise RuntimeError(txt)
    try: return json.loads(txt)
    except Exception: return txt

call("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                    "clientInfo": {"name": "trae-agent", "version": "1.0"}})
send("notifications/initialized", notify=True)

tool("call_command", {"id": "file.new", "params": {"name": "模型名"}})
tool("call_command", {"id": "solid.box", "params": {
    "length": 100, "width": 50, "height": 30,
    "corner": [0, 0, 0], "operation": "new", "body_name": "底板"}})
tool("call_command", {"id": "file.save_as", "params": {"path": r"D:\...\模型名.sc"}})
tool("call_command", {"id": "file.export_step", "params": {"path": r"D:\...\模型名.step"}})
tool("call_command", {"id": "file.export_stl", "params": {"path": r"D:\...\模型名.stl"}})
```

要点：
- `tools/list` 的结果是协议字段（`result.tools`），不要按 tool-call 的 `content` 解析。
- 启动必须带 `--allow-path <目标目录> --require-allow-path`，否则 save/export 会被拒绝。
- 文件路径用 Windows 绝对路径（Python 原始字符串或双反斜杠）。

## 4. 建模约定（本项目机台）

- 坐标系：X=宽、Y=深（+Y 为机台正面）、Z=高，毫米。
- 每个零件用 `body_name` 命名，中文可用；便于 `inspect_design`、BOM 与后续定位。
- 机台尺寸基准来自 `cad_drawing/app.js`（three.js 近似模型）：底座 1300×1100×625、顶面 745、上柜顶面 2055、前窗 860–1640、整机高约 2545。
- 关键组件：底座柜体+4 脚轮、上柜侧/后/顶板+前脸裙板/控制板+前窗玻璃、输送线+蓝色滑台+8 针床夹具、安全带总成（卷收器/织带/锁舌/锁扣/锚点）、9 相机（TopCam1-4、SideBCam1-4、SideFCam1）+横梁/型材、2 条形光源、HMI+显示器+三色按钮、三色警示灯。
- 装配层级从简：先全部建成根级实体，需要时再用 `component.from_bodies` 分组并 `assembly.bom` 出 BOM。

## 5. 已验证的一次完整流程

1. `file.new` 新建设计。
2. 逐条 `solid.box` / `solid.cylinder`（顺序调用比 batch 好排错），本次 65 个实体 0 失败。
3. `inspect_design {bodies:"names", sketches:false, timeline:false, joints:false, measure:false}` 核对实体清单。
4. `file.save_as {path, preview:true}` → `.sc`。
5. `file.export_step` → STEP；`file.export_stl` → 二进制 STL（圆柱细分后 100 mm 级模型约 10 MB，正常）。

## 6. MayCAD(.scene) 框架导入并合并装配

`.scene` 是 MayTec MayCAD 的 XML 工程（`software_branch_uid=win_maytec_maycad_64`），SolidCraft 不能直接打开，需要自行解析后重建实体。已验证的解析规则：

- 单位：XML 里的长度、平移、轮廓坐标都是 **cm**，一律 ×10 转 mm；`JSON` 节点里的矩阵平移是 mm，两套不要混用。
- `rotation` 是 **行优先 4×4 矩阵**：`r00,r01,r02,tx, r10,r11,r12,ty, r20,r21,r22,tz, 0,0,0,1`，平移在第 4 列（`position` 节点为空，不要找它）。
- 型材（`type=Profile`）：`length/width` 为截面尺寸、`height` 为拉伸长度；截面位于**局部 XZ 平面且相对原点居中**，沿**局部 +Y** 拉伸 `height`。世界坐标 = R·local + T。
- 面板（`type=Panel`）：`contour` 给出局部 XY 平面多边形，厚度取自 `profile` 名（如 `PANL_ACRY-6.0MM-BR` = 6mm），板体沿局部 −Z 方向长厚。
- MayCAD 场景是 **Y 轴向上**，转 SolidCraft 时把 Y/Z 互换改为 Z-up。
- **不要**对 X 取反做“左手系修正”：MayCAD 导出的 STEP/`.sc` 原生坐标与实机一致，额外镜像反而会把正面左下的 194×794 窄亚克力板翻到右下。左右方向一律用这块非对称窄板核对，玻璃双门等对称件看不出问题。
- 所有旋转都是 90° 整数倍，可直接对 8 个角点求世界 AABB，再用 `solid.box` 轴对齐重建，无需旋转命令。
- 上下两个独立场景对接：取各自「竖直立柱」（R 的局部 Y = 世界 +Y）的 X/Z 最小值对齐，上框底面落在底框最高面（含台面板厚度）上。
- 附件（SlotCover/Cover/Hinge/Lock/SlotAccessory）变换依赖父对象，可跳过并在交付说明里列出；型材按方棒简化，不建 T 槽与孔。
- 装配结构：`component.create {name}`（默认激活新组件）→ 逐个建实体；建下一个同级组件前先 `component.activate {component:0}` 回根节点，否则会嵌套。`assembly.bom {path, levels:"all"}` 可直接导出 CSV 物料清单。

本项目实例：`cad_drawing/seatbelt_inspection_machine_framework_bottom.scene`（12 根 40×40 + 1 块 ABS 台面板，高 530）与 `..._top.scene`（33 根型材 + 6 块亚克力板，高 1255）合并为 `seatbelt_inspection_machine_assembly.sc/.step`，52 个实体，总包络约 1292×886×1797 mm。

### 6.1 用 STEP 导出的 `.sc` 重建精确装配体（推荐）

1. `component.insert_design {path, name, structure:false}` 直接插入上、下框 `.sc`（保留真实型材截面/槽/孔），每个装配体 29 / 83 个实体，插入耗时 <0.5 s。
2. STEP 是 **Y 轴向上**：`occurrence.move` 用矩阵 `[1,0,0,tx, 0,0,-1,ty, 0,1,0,tz]` 一次完成 Y→Z 旋转与平移；底框取 X 中心 0、深度中心 0、底面 0，上框底面落在底框顶面（本项目 536 mm）。
3. **不做 X 镜像**。镜像只能靠 `solid.mirror(combine:false)` + `solid.remove(原体)` 实现，且会丢零件树；原生方向才是正确方向。
4. 交付给工控机 GUI 打开时，**必须用 GUI 自带的 `C:\Program Files\SolidCraft\solidcraft-cli.exe`（0.58.0）生成**：0.59.0 CLI 存的 `.sc` 在 0.58.0 GUI 里会提示「由新版本保存，格式 84 / 此版本可能无法读取 81，内容将缺失」。
5. 本项目结果：`cad_drawing/seatbelt_inspection_machine_assembly_fixed.sc/.step`，112 个实体，包络 1292×922×1794 mm，窄板在 X −599.5～−405.5（正面左下）。

## 7. 在工控机 192.168.1.99 上运行（本机算力不足时）

`solidcraft-cli.exe` 是单文件自包含程序（约 371 MB），**直接复制即可运行，不需要 Python 或 uv**。

- 本机位置：`C:\Users\<user>\AppData\Local\solidcraft\cli\<版本>\solidcraft-cli.exe`
- 工控机部署：`D:\JustSmartAuto\SolidCraft\solidcraft-cli.exe`（验证 `--version` 返回 0.59.0）
- 建模脚本与模型目录：`D:\JustSmartAuto\SolidCraft\build_exact.py`、`...\cad_drawing\`
- 上传/下载用 HTTP Shell 的 `/rfb/file/upload`、`/rfb/file/download`（ASCII 路径，multipart），大文件加 `--max-time 900`；下载后比对 `Get-FileHash` SHA256 确认完整
- 驱动脚本仍在工控机上用 Python 跑：`Start-Process python.exe build_exact.py -RedirectStandardOutput build_out.txt -RedirectStandardError build_err.txt -NoNewWindow`，这条 `/exec` 会超时属正常，之后轮询日志
- 实测：插入 33 个 `.sc`（上下框装配体 + 零件）不到 1 秒，112 个实体；`.sc` 6.2 MB、STEP 11.4 MB
- 需要把 `.sc` 链接关系一起带过去：打包 `framework_bottom`、`framework_top` 两个目录后 `Expand-Archive`，保持相对路径

## 8. 注意事项

- headless 会话不打开任何对话框，全部操作必须走命令。
- 命令失败会返回 `isError` 与文本原因，先读错误再重试，不要盲目重复。
- `file.save_as` 只接受 `.sc`；STEP/STL 必须用 `file.export_*`。
- 生成网格类文件（STL/3MF）体积大，不要提交到 git；`.sc` 与 STEP 可入库。
- 需要看图时连桌面端（bridged）或用 `view.*` 命令；headless 下没有 render 命令。
