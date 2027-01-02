# stl2stp-core API

## 范围与接口

`core/include/stl2stp/stl2stp.h` 是纯 C（C99 可编译）的公共接口。
实现使用 C++17 标准库和 OpenCASCADE；不包含 MFC、Windows API 或可视化模块。
Objective-C++ bridge 只需包含此头文件并持有 opaque `stl2stp_handle*`。
所有路径采用 UTF-8、NUL 结尾；调用时必须保持字符串、callback context 有效。

| English identifier | 含义 |
| --- | --- |
| `stl2stp_create` | 创建空 handle；失败返回 `NULL` |
| `stl2stp_destroy` | 销毁 handle；`NULL` 安全 |
| `stl2stp_last_error` | 读取上次诊断，不清空；`NULL` 读取当前线程的创建/null-handle 诊断 |
| `stl2stp_default_export_options` | 返回 `mode=STL2STP_MODE_ORIGINAL`、`sewing_tolerance=1e-6`、`merge_coplanar=0`，四个文本 metadata 和 `timestamp` 指针均为 `NULL`，`merge_angular_tolerance=1e-4`，`strict_original=0`，`weld_vertices=1`，`weld_tolerance=0`（自动） |
| `stl2stp_load_stl` | 自动识别 binary/ASCII STL，精确坐标去重，成功后替换网格 |
| `stl2stp_get_mesh_stats` | 返回 unique vertices、无向 unique edges、triangular faces 和 AABB |
| `stl2stp_weld_vertices` | 按容差焊接当前网格上近重合的开放边界顶点（就地修改，返回合并数）；在 `stl2stp_simplify` 之前调用 |
| `stl2stp_simplify` | QEM edge collapse，按目标三角面数简化当前网格 |
| `stl2stp_save_stl` | 写 little-endian binary STL；法向由顶点绕序重新计算 |
| `stl2stp_export_step` | 按 ORIGINAL / SEWING 模式写 STEP，可返回导出前的 topology |
| `stl2stp_export_iges` | 同一 B-Rep 管线写 IGES，可返回导出前 B-Rep topology |
| `stl2stp_read_step` | STEP read-back，返回 unique topology counts，不改变当前网格 |
| `stl2stp_scene_*` | 看 STEP：三角形、颜色、边线、装配树，见文末“看 STEP” |

`stl2stp_mesh_stats` 的 `minimum[3]` / `maximum[3]` 顺序均为 x/y/z。
`stl2stp_topology` 的 solids/shells/faces/edges/vertices 使用 `TopExp::MapShapes`
去重；shells 包含 solid 内的 shell，**不能**把 solids 与 shells 相加作为组件数。
导出时 `topology` 可为 `NULL`；read-back 时必须提供输出地址。
失败或取消不写入 stats/topology 输出结构体。
**导出前与 STEP 回读的计数不保证一致**：writer/reader 可修复/拆分无效或不连通拓扑。

## 返回码与错误处理

- `STL2STP_OK`（0）：成功；下一次返回 status 的操作会先清空旧诊断。
- `STL2STP_WARNING_PARTIAL`（1）：成功载入可用部分；文件截断、尾部不匹配、
  ASCII 语法不完整或零面积三角面被跳过。调用者应显示 `last_error`，不能当作完整模型。
- `STL2STP_WARNING_TARGET_NOT_REACHED`（2）：正常结束并保留最佳简化结果，但未达到目标。
- `STL2STP_WARNING_NOT_SOLID`（3，core/fixes 追加）：网格不封闭，已写成开放 shell（STEP
  `SHELL_BASED_SURFACE_MODEL` / `OPEN_SHELL`，IGES 曲面），**没有实体**。UI 应提示“模型不封闭，已导出为曲面”。
- `STL2STP_WARNING_REPAIRED`（4，core/fixes 追加）：输出有效，但输入被修复过：丢弃零面积三角形、
  统一/翻转三角形朝向、非流形或校验失败时自动改用 SEWING、或共面合并结果无效而被撤销。详情见 `last_error`。
- `STL2STP_WARNING_METADATA_CHANGED`（5，core/fixes 追加）：IGES metadata 含非 ASCII 字符，已替换为 `?`。
- 同时出现多种情况时只返回一个码，优先级 NOT_SOLID > REPAIRED > METADATA_CHANGED；`last_error`
  用 `; ` 列出全部说明。新增码只追加在末尾，已有数值永不改变。
- `STL2STP_ERROR_ARGUMENT`（-1）：null handle/必需输出、空路径、零目标面数、非法公差。
- `STL2STP_ERROR_IO`（-2）：输入/输出打开、读取、写入或发布失败。
- `STL2STP_ERROR_FORMAT`（-3）：无完整有效三角面、非有限坐标、STL 范围溢出或无可转移 STEP。
- `STL2STP_ERROR_EMPTY`（-4）：需要网格的操作在空 handle 上调用。
- `STL2STP_ERROR_CANCELLED`（-5）：取消；原网格、目标文件及返回 topology 不变。
- `STL2STP_ERROR_OCCT`（-6）：OCCT 构面/缝合/转移异常或 mesh-only build 无 exchange 支持。
- `STL2STP_ERROR_MEMORY`（-7）/ `STL2STP_ERROR_INTERNAL`（-8）：内存或其它实现异常。

正返回码是带诊断的成功，负返回码是失败。所有 API 阻止 C++ 异常穿越 C ABI。
`last_error` 返回库管理的字符串指针，不能 free；下次修改此 handle 的诊断或 destroy
后指针失效。需要长期保留应立即拷贝。传入无效/已销毁的非 NULL 指针属于调用者错误。

```cpp
#include <stl2stp/stl2stp.h>

stl2stp_handle* mesh = stl2stp_create();
if (mesh) {
    stl2stp_status status = stl2stp_load_stl(mesh, "model.stl", nullptr);
    if (status >= STL2STP_OK) {
        stl2stp_export_options options = stl2stp_default_export_options();
        options.merge_coplanar = 1;
        stl2stp_topology topology = {};
        status = stl2stp_export_step(mesh, "model.step", &options, nullptr, &topology);
    }
    stl2stp_destroy(mesh);
}
```

实际 bridge 应检查每个 status，并在下一次操作前读取 warning/error。
export 的 `options=NULL` 等价于 default options；不要使用全零 options（公差 0 非法）。

## core/fixes：导出校验与修复（2026-10-20 代码审查后）

ORIGINAL 默认模式在建完 B-Rep 后不再“无条件包成一个 solid 并返回 OK”。除非
`strict_original=1`，流程是：

1. 焊点（与原版相同的 `Poly_MergeNodesTool`）后，丢弃面积小于 `1e-12 × 包围盒对角线²`
   的三角形（共线/极细），计入 REPAIRED。
2. 统计每条无向边被几个三角形使用。有边被 3 个以上三角形共用（非流形）→ 整体改用 SEWING（REPAIRED）。
3. 按共享边做连通分量，沿 BFS 统一每个分量的三角形绕序；无法统一（不可定向）→ 改用 SEWING。
   封闭分量按有符号体积判断内外，体积为负则整体翻转。有任何三角形被翻转 → REPAIRED。
4. 每个封闭分量单独成一个 shell + solid；开放分量只写成 shell（NOT_SOLID）。多个分量放入 compound，
   STEP 中写成多个 `MANIFOLD_SOLID_BREP` / `SHELL_BASED_SURFACE_MODEL`。
5. 对结果做 `BRepCheck_Analyzer`；无效 → 改用 SEWING（REPAIRED）。
6. 对**有效、封闭、朝向一致、单一连通**的输入，以上步骤不改变任何三角形，几何与拓扑和旧版完全一致
   （见 `docs/core-validation.md` 的逐字节对比）。唯一的额外开销是一次 BRepCheck。

SEWING 模式本身不变；若结果含开放 shell 或游离面，同样返回 NOT_SOLID。

`strict_original=1` 保留旧版逐字节行为：不丢面、不定向、不拆分、不校验，开放/翻转网格仍会
被写成无效实体并返回 OK。只用于和原桌面版逐字节对比，**不要在 App 中使用**。CLI：`--strict-original`。

### 共面合并容差

`merge_coplanar=1` 时：角度容差 `merge_angular_tolerance`（弧度，默认 `1e-4`，`0` 表示默认，
允许范围 `[0, 0.1]`，否则 `STL2STP_ERROR_ARGUMENT`；CLI `--merge-angle`）。线性容差取
`max(sewing_tolerance, 1e-6 × 包围盒对角线, 4 × FLT_EPSILON × 最大坐标绝对值)`，后一项覆盖 float32
STL 的量化误差。合并前后各做一次 BRepCheck：原本有效、合并后无效时撤销合并，返回 REPAIRED。
旧版没有设置角度容差，OCCT 默认 `1e-12` rad，斜放的平面几乎合并不了。

### STEP 写出

不再“先写临时 STEP 再整份逐字符重写一遍”。`STEPControl_Writer::WriteStream` 直接写进一个
流式过滤器（`StepStringFilter`），一次完成 `\X2\005C\X0\` → `\\` 和长字符串换行合并，
1 MB 分块落盘，分块时检查取消。输出字节与旧实现相同（测试与逐字节对比确认）。

### IGES metadata 只写 ASCII

IGES 5.3 的字符串常量是 ASCII；按字符计数的读取器遇到 UTF-8 会读错 Hollerith 长度。
author / organization / product / description / 文件名中每个非 ASCII 码点（以及非法 UTF-8 字节）
替换为 `?`，返回 `STL2STP_WARNING_METADATA_CHANGED`。195 字节上限按替换后的 ASCII 计算。
STEP 不受影响，仍用 `\X2\`/`\X4\` 无损编码。单引号在 STEP 中按规范写成两个单引号，不替换。

## core/weld：近重合顶点容差焊接（2026-10-21）

STL 读取按**精确坐标**去重。生成器/导出器常把同一个点写成相差几个 float ULP 的不同坐标（典型：UV 球极点
`sin(π) ≠ 0`），精确合并后网格上留下微小缝隙，ORIGINAL 导出只能得到开放 shell（NOT_SOLID）。
`core/src/weld.cpp` 在精确合并之后再做一次容差焊接。

- **容差**：`tol = max(1e-6 × 包围盒对角线, 2 × FLT_EPSILON × 最大坐标绝对值)`。
  - `1e-6 × 对角线`：1 m 的零件对应 1 µm，约为 float32 在该尺度的 16 个 ULP；与 `sewing_tolerance` 默认值 `1e-6`
    和共面合并的线性容差同量级，远小于任何有意建模的特征。
  - 后一项是 float32 精度下限：零件远离原点时，`1e-6 × 对角线` 可能小于坐标本身的量化步长。
  - `weld_tolerance > 0` 时按调用方给的值（模型单位）使用，只做下限钳制 `≥ 1e-18 × max(对角线, 最大坐标)`；
    `≤ 0` 表示自动；NaN/Inf → `STL2STP_ERROR_ARGUMENT`。
- **算法**：边长 = `tol` 的均匀网格哈希，查 27 个邻格，贪心地把顶点并入最近的代表点（不传递），整体 O(n)。
- **防护**：
  1. 只有**开放边界顶点**（精确合并后位于只被一个三角形使用的边上）参与焊接、也只有它们能当代表点。
     封闭的扇区永远不动，所以薄壁、薄片（两侧面相距只有容差的几倍）不会被压扁。
  2. 一个顶点不会并入已经包含它自身某个三角形其它顶点的簇，因此焊接**不会让任何三角形退化**；
     真实存在的、短于容差的极短边保持原样。
  3. 索引上限 2^32。
- **生效位置**：
  - ORIGINAL 导出（`make_original_shape`）在 `Poly_MergeNodesTool` 之前应用；有顶点被焊接时追加说明
    `N near-coincident vertex(es) welded (tolerance X)`，状态为 `STL2STP_WARNING_REPAIRED`。
  - `stl2stp_weld_vertices(handle, tolerance, &merged)`：对已加载网格就地焊接（压缩顶点、重映射三角形、
    丢弃退化三角形），供简化前调用——QEM 只在拓扑连通的网格上才能保持封闭。
  - SEWING 本身按 `sewing_tolerance` 缝合，不额外焊接。
- **开关**：`stl2stp_export_options` 末尾追加 `int weld_vertices`（默认 1）与 `double weld_tolerance`（`<=0` 自动）。
  `weld_vertices=0` 或 `strict_original=1` 时保持精确坐标合并的旧行为。CLI：`--no-weld`、`--weld-tol UNITS`
  （convert 与 simplify 均可；simplify 时 CLI 先调用 `stl2stp_weld_vertices` 并打印 `weld_ms`、`welded_vertices`）。
  调用方须用新版头文件重新编译（options 结构体变大）。
- **测试**：`weld_open_pole`（开放极点球：焊接开 → REPAIRED、63 个顶点被焊接、1 个有效 solid、3968 faces；
  关 → NOT_SOLID；strict → OK；API 焊接后 1986 顶点；50%/25% 简化后 0 条边界边、1 solid）、
  `weld_guards`（容差 2× 与 100× 的薄片不焊接、体积不变；细长三角形 p/q 保留而 r 被并入；`1e-20` 覆盖值不焊接；
  NaN → ERROR_ARGUMENT）。全部 CTest 122/122 通过。
- **耗时**（Release，WSL，STEP ORIGINAL，单次运行，秒，焊接开 / 关）：sphere5k 3.32/3.44，sphere20k 14.02/13.82，
  box20k 14.20/13.93，sphere50k 38.68/39.82，sphere50k 简化 50% 18.76/19.36（`weld_ms` 4.6），
  开放极点 sphere50k 36.92/36.68（焊接 199 个顶点，solids 1 / 0），sphere100k 86.96/82.02，box100k 79.73/78.42。
  差异在单次运行噪声范围内。

## STL 与 QEM 语义

Binary STL 读取声明面数和文件长度，最多取两者容许的完整 50-byte records。
不足 84-byte header 或没有完整有效面不产生伪网格；`solid` 开头的 binary
通过长度与非文本字节识别，不能只按首词判定 ASCII。
ASCII 使用 classic locale，完整 `endfacet` 才接纳一个 facet，支持多个 `solid`。
没有 `endsolid`、半个 facet 或非法尾部保留完整前缀并报告 warning。
任意位置的 NaN/Inf 坐标会失败，不静默接受；零面积三角面从非退化视图中跳过并报告 warning。
原始 facet 顺序另保留供 ORIGINAL 焊接使用；重复顶点面由原式索引过滤，不写入 B-Rep。
三个不同节点的共线面：`strict_original=1` 时 ORIGINAL 照原版构面；默认在导出时丢弃并返回 REPAIRED。
只有共线面时仍能带 warning 载入，但 mesh stats 的 faces/edges 为 0，
两种模式的导出（默认设置）、QEM 和 STL save 都返回 `STL2STP_ERROR_FORMAT`。
`vertices` 和 AABB 包含读取保存的节点（可能有仅由共线面引用的节点），
`faces`/`edges` 统计非退化视图，不能把 stats.faces 当成 ORIGINAL 一定写出的面数。
坐标焊接仅使用 exact equality，**不是**公差聚类；统计包含三角面内部的对角线。

**core/fixes 之后的 QEM**（详见 `docs/CHANGES-from-original.md` 第 9 节）：面 quadric 按面积加权；
开放边界边（以及非流形边）加“过该边、垂直于相邻面”的约束平面（权重 `1e3 × 边长²`），开放网格不再
从边界被“吃掉”；坍缩前检查 link condition、对顶点度数（内部 >3、边界 >2）、合并后度数 ≥3、
“两端都在边界但边不在边界”禁止坍缩，保证结果是流形且无重复面；第一阶段要求相邻面法向夹角
余弦 > 0.25 且三角形质量不低于 0.05（或不比原来差），达不到目标时第二阶段只放宽这两项几何检查；
最优点求解的条件数判断与截断范围都相对于模型尺寸，结果与单位无关。下面一段描述的是迁移时的基础，
其中“normal-flip guard”现已被上述检查取代。

QEM 迁移了 reference `MeshSimplify.cpp` 的平面 quadrics、3×3 最优点求解、
端点/中点回退、greedy priority queue、normal-flip guard 和每条边最多 16 次延迟重试。
目标从 keep-ratio 改为正整数 `target_faces`；闭合模型一次 collapse 通常删除两面，
因此可低于目标一面。候选耗尽时返回带诊断的最佳非空结果，不承诺所有目标可达。
使用 vertex generation 检查移除过期 heap entries、按 edge id 打破等价 cost，
并明确评估真正的 midpoint（reference 的 `mid=best` 并非总是真正的中点）。
这些改进意味着不保证与原桌面版逐顶点/逐字节相同的简化结果。
normal-flip guard 不是非流形输入修复器，也不承诺任意模型严格保拓扑。

## Conversion mode 与导出边界

```c
typedef enum stl2stp_mode {
    STL2STP_MODE_ORIGINAL = 0,
    STL2STP_MODE_SEWING = 1
} stl2stp_mode;
```

`stl2stp_export_options` 顺序为 `sewing_tolerance`、`merge_coplanar`、`mode`，
再在末尾追加 `const char* author`、`organization`、`product`、`description`。
C++17 声明固定 underlying type 为 `int32_t`，使任意 C 传入的 32-bit 枚举值
都可以安全验证，不先触发 UBSan 的 invalid enum load；C99 端使用普通 enum，
C header 测试检查其大小为 4 bytes。不要用 `-fshort-enums` 编译 bridge。
未知 mode 返回 `STL2STP_ERROR_ARGUMENT`，不改变文件或 topology。
这不是旧已编译客户端的 ABI 兼容承诺：结构体大小已经改变；旧客户端没有初始化
新增字段，**库和 bridge 必须一起重新编译**。
建议总是使用 `stl2stp_default_export_options()` 初始化，不手工猜结构体布局。

**默认是 ORIGINAL，不是 SEWING**，因为所给桌面导出算法共享节点/边并直接
组装一个 shell/solid，没有 Sewing。`options=NULL` 也使用 ORIGINAL。
`merge_coplanar` 是两模式独立可选项，默认关闭。

### ORIGINAL (`STL2STP_MODE_ORIGINAL`)

复现 reference 的 `MakeVertex` → 共享无向 `MakeEdge` → `MakeWire`（仅显式反转
第一条带负号的边）→ `MakeFace` → `BRep_Builder` 单 shell → `BRepTools::Update`
→ 无条件单 solid 顺序。不 Sewing，不自动按组件分壳，不强制修复面方向。
未简化 STL 的 ORIGINAL 视图使用 `RWStl` 相同的 `Poly_MergeNodesTool(M_PI/2,0.0)`
及 float32 键焊接；简化结果直接用自己的共享节点，不再次按 STL 键焊接。
只过滤重复节点的退化面，保留节点不同的共线面和重复三角形，交给 OCCT 构面。
若 OCCT 构造失败返回 `STL2STP_ERROR_OCCT`，不能保证任意共线/非法网格都成功。
额外检查有限坐标、float32 key 范围和 OCCT int 索引范围，超界返回 FORMAT。

（以下为 `strict_original=1` 的旧行为。）开放/断开输入同样先组装单 solid，**不代表它是有效闭合实体**；
回读可以变成多个 shells/solids。例如 two-shells 导出前 1 solid / 1 shell，OCCT 8.0.1 回读为 2 / 2。
默认（`strict_original=0`）见上文“core/fixes：导出校验与修复”：two-shells 导出为 2 solids。
没有隐含 100000 面上限，没有交互确认或自动简化，相当于桌面大面数提示选择“是”。
UI 应自行提示/限流；CLI 只有显式 `--simplify N` 才执行简化。

STEP 保留 `STEPControl_AsIs`、`compgraph=true`；metadata 刻意不复刻原版硬编码，
与 SEWING 一样默认空、由调用者配置，详见后文。
文件名 metadata 使用最终 basename，不使用原子写出的临时文件名。
如 reference 一样，不覆盖 schema/unit/precision；OCCT 8.0.1 的未修改默认值为
STEP AP214IS、STEP/IGES MM、precision mode Average。原进程配置未有证据，
不能声称历史桌面输出精度/单位恒等于这些 8.0.1 默认值。

### SEWING (`STL2STP_MODE_SEWING`)

保留本库此前行为：非零面积三角面按绕序用 `MakePolygon` / `MakeFace` 构造，
`BRepBuilderAPI_Sewing(tolerance,true,true,true,false)`，闭合 shell 在可定向时
构造 solid，开放 shell 保持 shell；多个组件放入 compound。
STEP 显式 AP214IS / MM；IGES 使用 MM。metadata 与 ORIGINAL 使用同一管线。
`sewing_tolerance` 默认 **1e-6 模型坐标单位**，不是 reference 的公差。

### 独立共面合并与 CLI

`merge_coplanar=1` 使用 `ShapeUpgrade_UnifySameDomain` 合并 faces/edges，
不拟合曲面；对 ORIGINAL 已组装的形状或 SEWING 的 sewn shape 应用同一选项。
`sewing_tolerance` 同时用于共面合并；所有模式都要求它是有限正数，
但 ORIGINAL 且 merge 关闭时不用它改变建模公差。
STL 本身没有单位字段，不自动推断或缩放单位。
IGES 使用 BRep 模式（`write.iges.brep.mode = 1`，构造函数的 mode 参数为 1），
写出 MSBO（实体 186）和壳，闭合网格用 `IGESControl_Reader` 回读为壳/实体。
OCCT 8.0.1 未注册旧键 `write.brep.mode`（`IVal` 返回 0，即 Faces），因此不再查询它。
单位仍是毫米（`write.iges.unit`，缺省 MM）。
IGES topology 计数是导出前 B-Rep；回读闭合性由回归测试用 `IGESControl_Reader` 检查。

```sh
stl2stp-cli convert in.stl out.step --mode original
stl2stp-cli convert in.stl out.step --mode sewing --merge-coplanar
stl2stp-cli convert in.stl out.step --author '致知屋' --org '测试公司' --product '测试产品' --description '测试描述'
stl2stp-cli convert in.stl out.step --timestamp '2024-02-29T18:52:00.123+08:00'
```

省略 `--mode` 等价于 `original`。CLI 在导出前打印 `mode=original` 或 `mode=sewing`；
未知、重复或缺值选项失败。完整原始行号、隐式公差、prompt 和 API 替代见
`docs/original-conversion.md`；实测拓扑与测试边界见 `docs/core-validation.md`。

## 文件 metadata：文本默认空、日期默认当前 UTC（OCCT 8.0.1 实测）

四个字段都是 UTF-8、NUL 结尾 C 字符串；`NULL` 和 `""` 均表示空，
`options=NULL` 也不会恢复旧硬编码。库在首次 callback 和获取 exchange mutex **之前**
将四个文本和非 NULL timestamp 复制为私有 `std::string`，不保存 caller 指针。调用者只需在同步调用期间
提供有效内存，不必保留到调用之后；不能与最初的复制并发修改这些字符串。
默认文件不含 `VINCENT`、`STL2STP` 或 `STL TO STEP FILE`。

| 字段 | STEP | IGES |
| --- | --- | --- |
| `author` | `FILE_NAME.author` 的唯一列表元素 | Global 参数 21 author |
| `organization` | `FILE_NAME.organization` 的唯一列表元素 | Global 参数 22 company |
| `product` | `FILE_NAME.originating_system`，每个 `PRODUCT.id` / `PRODUCT.name` | Global 参数 3 send/product、5 system id |
| `description` | `FILE_DESCRIPTION.description` 的唯一列表元素 | Start section（IGES Global 没有 description 槽位） |
| `timestamp`（options 最后一个字段） | `FILE_NAME.time_stamp` | Global 参数 18 文件生成日期、25 模型创建/最后修改日期 |

### 时间戳约定

`timestamp=NULL`（含 `options=NULL`）每次导出重新取当前时间，默认采用 UTC：
`YYYY-MM-DDTHH:MM:SSZ`，不是本地无时区时间，也不是可复用的初始化常量。
四个文本 metadata 的默认空行为不变。`timestamp=""` **无效**，返回
`STL2STP_ERROR_ARGUMENT`；本接口不提供空日期 opt-out。

覆盖值接受如下明确的 ISO 8601 extended calendar-date 子集：
`YYYY-MM-DDTHH:MM:SS[.fraction][Z|+HH:MM|-HH:MM]`；四位年份 0001–9999，
Gregorian 日历（含世纪闰年规则），小时 00–23、分/秒 00–59，offset 小时 00–23、
分钟 00–59，小数若存在必须为一个或多个 ASCII 数字。必须大写 `T`/`Z`、必须含秒，
可省略时区（视为 UTC），不接受 basic/week/ordinal date、24:00、闰秒 60、逗号小数或前后空白，
也不接受 `+0800` 这种无冒号 offset。
非 NULL 覆盖值在 STEP 中按 offset **转换为 UTC** 后以 `Z` 结尾写入（小数位原样保留）；非法语法/日期不发布目标文件。
CLI `--timestamp ISO8601` 使用同一校验，缺值/重复 flag 无效。

IGES 5.3 的日期数据没有 timezone / fractional-second 槽位。本库将覆盖值按 offset
**转换为 UTC**，`Z` 或无 offset 的值已视为 UTC。使用纯 Gregorian 日历算术处理
跨日、跨月、跨年及闰年，不依赖本地时区、环境变量或 `timegm`。小数秒直接截断，不四舍五入，
写成 `15HYYYYMMDD.HHNNSS`；例如 `2026-10-20T18:52:00+08:00` 产生
`15H20261020.105200`，`2024-02-29T18:52:00.123+08:00` 产生 `15H20240229.105200`。
若 UTC 转换超出四位年份 0001–9999，则返回 `STL2STP_ERROR_ARGUMENT`（STEP/IGES 均适用）。
STEP（`core/utc-timestamp` 起）写同一个 UTC 时刻：`YYYY-MM-DDTHH:MM:SS[.fraction]Z`，与 IGES 使用同一套换算；`Z`、`+00:00`、`-00:00` 和无 offset 的值都统一写成 `Z`，小数秒逐字保留（IGES 才截断）。例如 `2026-10-21T10:30:00+08:00` → `2026-10-21T02:30:00Z`，`2026-10-21T10:30:00-05:30` → `2026-10-21T16:00:00Z`，`2024-02-29T18:52:00.123+08:00` → `2024-02-29T10:52:00.123Z`。此前版本在 STEP 中逐字保留原 offset。默认值取 UTC，两个 IGES 日期字段使用同一次采样。
参数 18 是生成本 IGES 文件的日期；参数 25 是所传模型创建/最后修改的日期，
**不是文件系统 mtime**。STL 输入没有独立模型修改时间来源，所以新建导出模型的
两个字段使用相同值；覆盖值也同时控制两者，不推测输入文件 mtime。

核对 OCCT `IGESData_GlobalSection::{SetDate,SetLastChangeDate,Params}`：setter 接受
原始 `YYYYMMDD.HHNNSS`，内部去除已有 Hollerith 前缀，`Params` 再写出长度 15 的
Hollerith。`IGESData_IGESModel::{Print,VerifyCheck}` 将其明确映射到参数 18/25，
接受 13/15 字节日期；测试同时验证实际参数位置、字节和 OCCT global-section 检查。
`GlobalSection.hxx` 的 `NewDateString` mode 注释与实现的 -1/0 年份长度相反；
本库直接组装四位年，不依赖该有歧义的 mode 注释。
IGES 5.3 原始规范 PDF 未能在线获取（DNS / approval reviewer 阻断）；上述实现契约
已用只读 OCCT 8.0.1 源码核对，不宣称已经完成原规范逐条审核或第三方 CAD 认证。

追加字段改变了 options 的结构大小；调用方必须与更新后的头文件重新编译，
不支持把旧二进制布局传入新版库。建议总是从 `stl2stp_default_export_options()` 初始化。

两格式的文件名均使用最终输出 basename（含扩展名），不使用事务临时路径。
STEP `PRODUCT.description` 不另写 description，保持 writer 的空值。
IGES receiver、interface/preprocessor version、application protocol 都明确设为空，
不是从宿主用户/组织/系统推断。IGES description 不冒用 application protocol 字段。

### 参数名、默认回退和清空范围

核对源文件（相对只读 `OCCT-8.0.1/src/`）：

- `DataExchange/TKDESTEP/APIHeaderSection/APIHeaderSection_MakeHeader.cxx` 默认注入
  `Author`、`Open CASCADE`、`Open CASCADE STEP processor 8.0`、
  `Open CASCADE 8.0`、authorisation `Unknown`、当前 timestamp 和 `Open CASCADE Model`。
  本库在 Transfer 后用 MakeHeader setter 全部覆盖；preprocessor、authorisation
  清空，timestamp 使用上述当前 UTC / 显式覆盖值。
- `DataExchange/TKDESTEP/STEPConstruct/STEPConstruct_ContextTool.cxx::GetProductName`
  在 `write.step.product.name=""` 时回退成 `Product`，并可追加层级序号。
  本库每次设置该全局参数并恢复，同时在 Transfer 后遍历 `StepBasic_Product`
  明确设置 id/name；实测默认是 `PRODUCT('','','',(#8))`，不会残留 `Product` / 序号。
- `DataExchange/TKDEIGES/IGESData/IGESData.cxx` 注册的真实文本参数为
  `write.iges.header.author`、`write.iges.header.company`、`write.iges.header.product`、
  `write.iges.header.receiver`；没有猜测使用 `write.iges.header.system` 等不存在的键。
  author 原默认宿主用户名，product 原默认 `Open CASCADE IGES processor 8.0`。
  本库每次设置上述四个参数并恢复，ComputeModel 后再覆盖模型 GlobalSection。
  实测默认 Global 参数 3、5、6、12、21、22、26 均是空参数；18、25 写入日期。

默认 cube 的 STEP header 示例（日期每次导出变化；两模式相同约定）：

```text
FILE_DESCRIPTION((''),'2;1');
FILE_NAME('default.step','2026-10-20T11:00:00Z',(''),(''),'','','');
FILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'));
```

**仍然非空的是格式/几何所需值，而不是被迫泄漏的作者或应用 metadata：**

| 范围 | 实测值（cube，未改 OCCT 全局 schema/unit/precision） |
| --- | --- |
| STEP filename | `default.step`（按实际 basename 改变） |
| STEP implementation level / schema | `2;1` / `AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }` |
| STEP AP214 data context | `international standard`、`automotive_design`、`2000`、`core data for automotive mechanical design processes`；PRODUCT_CONTEXT `mechanical`；PRODUCT_DEFINITION `design`；PRODUCT_DEFINITION_CONTEXT `part definition` / `design`；product category `part` |
| STEP geometric context | `2D SPACE`、`Context #1`、`3D Context with UNIT and UNCERTAINTY`；MM length、radian、steradian；uncertainty `1.E-07`，标签 `distance_accuracy_value` / `confusion accuracy` |
| IGES filename（参数 4） | `default.igs`（按实际 basename 改变） |
| IGES 分隔符 | 参数 / record 默认 `,` / `;`（Global 前两个槽位为空表示默认分隔符） |
| IGES 数字能力（7–11） | `32,308,15,308,15` |
| IGES scale / units（13–15） | `1.,2,2HMM`（scale 1，unit flag 2，MM） |
| IGES line weight（16–17） | `1,0.01` |
| IGES resolution / max coordinate（19–20） | `1E-07,1.`（随模型/公差变化） |
| IGES version / drafting standard（23–24） | `11,0`（IGES 5.3，未指定 drafting standard） |

这些结构/单位/精度字段不属于四个文本选项，刻意保留，不通过清空破坏几何语义。
ORIGINAL 仍尊重外部配置的 schema/unit/precision；SEWING 仍为 AP214IS/MM。
作者、组织、产品、描述、处理器版本和授权保持可空；日期现在必须有效且非空。
本次未认证其它 CAD/严格 schema validator，不将 OCCT 回读成功等同于正式互操作认证。

### 中文编码与 OCCT 限制

核对 `StepData_StepWriter::{Send,CleanTextForSend}`：OCCT 8.0.1 不自动把 UTF-8 转成
Unicode directive；会自动加倍普通单引号和反斜杠，但识别到已有 directive 时逐字保留。
STEPControl 注册参数中没有 `write.step.unicode` 等写出 UTF-8 转换开关；
`read.step.codepage=UTF8` 是 reader 参数，不是 writer 编码设置。

本库对 header 文本、最终 basename 和每个 `PRODUCT.id/name` 验证 UTF-8，拒绝 overlong、
截断、surrogate 或超出 U+10FFFF 的序列（ARGUMENT）。BMP 用大写四位 UTF-16 code unit
`\X2\hhhh...\X0\`，非 BMP 用大写八位 scalar `\X4\hhhhhhhh...\X0\`，同类相邻字符
共用一个 directive。示例：`致知屋` → `\X2\81F477E55C4B\X0\`，
`😀𠮷` → `\X4\0001F60000020BB7\X0\`。ASCII 不改变；单引号仅交给 writer 一次，
最终字节为 `''`，不二次转义。

字面反斜杠先作为单独的 `\X2\005C\X0\` 交给 writer，避免 OCCT 把用户文本
`\X2\0041\X0\`、`\N\` 等误识别为 directive；写出后在临时文件的字符串 token 内
流式归一化为标准字节 `\\`。同一流式处理去掉 writer 在长字符串内部插入的物理
CR/LF，防止 directive 或加倍单引号被 OCCT 的 72 列换行拆开。
这不是对 caller 文本作全文件替换；仅处理 writer 的 string token，空间占用有界，
取消/IO 失败仍不发布目标文件，不修改只读 OCCT。用户的字面 STEP directive 可逐字回读。

实测 OCCT 默认 UTF8 reader 对 X2 中文、X4 emoji/U+20BB7、单引号、反斜杠均能还原，
包括 MakeHeader author/organization/description/originating_system 和 PRODUCT id/name，
长字符串和非 ASCII basename 也通过。测试直接比较原 UTF-8 值，不需要 encoded-form
fallback 或自定义解码器；文件字节另以独立的固定 hex 对照验证，避免只测试同一编解码器。

**core/fixes 起 IGES metadata 只写 ASCII**：非 ASCII 码点替换为 `?` 并返回
`STL2STP_WARNING_METADATA_CHANGED`（例如 `致知屋` → `3H???`，`测试公司` → `4H????`）。旧版保留原始 UTF-8
字节（`9H致知屋`），CAD 验证中发现按字符计数的读取器会读崩，因此改为 ASCII。
固定记录按 72 字节数据 + 8 字节 section/序号切分；Hollerith 可跨记录。
实测 OCCT GlobalSection author/company/send/system id 回读均得到原字符串。
setter 会把开头形如 `6H...` 的输入误当成 Hollerith，本库先包一层长度前缀，
保证用户的字面字符串 `6Hliteral` 也不被剥掉。

OCCT `IGESData_GlobalSection.cxx::Params` 使用 `char text[200]`，`MakeHollerith`
使用无边界 `Sprintf`。因此本库对 IGES author/organization/product/最终 basename
各限制 **195 字节**（按 ASCII 替换后计算；195 + `195H` + NUL = 200）；超限返回 ARGUMENT，
不截断、不写文件。STEP 不受此上限限制。
IGES 的四个 metadata 文本和 basename 不允许 CR/LF（ARGUMENT），避免原始换行
破坏 80 字节物理记录；description 无 195 字节上限，但仍须为单行。

IGES description 写在 Start section，同样先转成 ASCII。旧版的“纯中文 Start 经 OCCT 回读为空”
（`IGESFile_ReadHeader` 用 signed `char > 32` 去行尾空白）因此不再出现：`测试描述` 写成 `????`，可原样回读。

## Progress、取消与线程

可传 `stl2stp_callbacks`；任一 callback 为 NULL 都允许，整个结构为 NULL 也允许。
`progress(fraction, user_data)` 同步运行在调用线程，fraction 单调且在 [0,1]，
成功操作包含 0 和 1。`cancelled(user_data)` 返回非零要求取消。
加载、QEM、STL 写入在循环中检查；OCCT Sewing、STEP/IGES transfer 使用
`Message_ProgressIndicator` + `Message_ProgressRange`。callback 取消在 indicator 内
转为 `UserBreak`，不会从 OCCT progress 析构中抛异常。

没有 progress hook 的 OCCT `ReadFile`、`UnifySameDomain::Build`、writer `Write`
及 IGES `ComputeModel` 只能在调用前后检查，**不保证即时中断这些阶段**。
progress 的 1 表示结果准备好发布；取消 callback 即使在该时刻要求取消也不会替换目标。
导出及 STL 保存先写同一目标目录下的独立临时目录，成功后 rename 发布；失败清理临时文件，
不删除/覆盖既有目标。缺失目标父目录是 I/O error，不自动创建。

同一 handle 的所有操作（包括读取诊断和 destroy）必须由调用者串行化。
不同 handles 的 mesh 操作可并行；库内部 exchange mutex 串行化所有 OCCT exchange，
因为 `Interface_Static` 是进程全局设置。锁覆盖构面、controller 初始化、所有参数设置、
Transfer/AddShape/ComputeModel、header 修改、Write 和发布，也覆盖 STEP read-back。
每次 export 用 RAII 保存/恢复所修改的 STEP schema/unit/product 和 IGES 四项 header 参数，
成功、取消、异常路径都恢复；先有 controller 初始化，初始化的参数注册仍保留。
不同 handles 的两种格式/两模式导出不能并行进入 OCCT，等待锁时仍轮询取消。
外部直接使用 OCCT 的调用
不受本 mutex 保护，必须由应用额外协调，不能同时修改相关 OCCT 全局参数。
callback 不得重入库或销毁 handle，不得从 C/Objective-C/Swift callback 抛异常；
UI 更新应 dispatch 到 main queue。跨线程取消用原子状态 + callback，不要用存在数据竞争的普通 int。

## CMake 与 OCCT linkage

最低 CMake 3.16，C++17。完整构建默认 `STL2STP_WITH_OCCT=ON`：

```sh
cmake -S core -B build/core-linux -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=g++-10 -DCMAKE_C_COMPILER=gcc-10 -DOCCT_ROOT="$OCCT_PREFIX"
cmake --build build/core-linux
ctest --test-dir build/core-linux --output-on-failure
```

`OCCT_PREFIX` 应由调用者设置到获准读取的已安装 OCCT 前缀；本项目不安装系统依赖，
也不自动读写 home。Ubuntu 20.04 + OCCT 8 请使用 g++-10，避免默认 g++ 9.4。
`OCCT_INCLUDE_DIR` 优先用户覆盖，否则从 `OCCT_ROOT/include/opencascade` 或
`OCCT_ROOT/inc` 查找；`OCCT_LIBRARY_DIR` 同理从 lib/lib64 推导。
请用独立 build directory 切换 OCCT 安装，避免 CMake cached 路径混用。

直接选择 toolkits：`TKernel`, `TKMath`, `TKG2d`, `TKG3d`, `TKGeomBase`, `TKBRep`,
`TKGeomAlgo`, `TKTopAlgo`, `TKPrim`, `TKBO`, `TKBool`, `TKShHealing`, `TKXSBase`, `TKDESTEP`, `TKDEIGES`；
安装中有 `TKDE` 时也加入。优先采用安装配置提供的 imported targets 以携带静态依赖，
否则查找明确目录内的 toolkit libraries。仅使用标准 `Threads` 与平台 `CMAKE_DL_LIBS`
辅助 OCCT 运行时。不调用/显式链接 `TKV3d`, `TKOpenGl`, `TKService`；配置时检查
直接选择的 libraries，禁止显式添加这些 visualization toolkits。
按约定，允许 OCCT DataExchange 自身的 transitive dependencies：实际 OCCT 8.0.1
即使关闭 Visualization / ApplicationFramework modules，仍依赖 `TKXCAF` / `TKCAF`
及 `TKV3d` / `TKService` 等。本库不使用这些 toolkit 的可视化 API；不得删除 OCCT
所需的 imported-target 依赖。实测链接闭包不含 `TKOpenGl` / OpenGL / FreeType。
Linux build/install RPATH 指向选定 `OCCT_LIBRARY_DIR`；使用
`LINKER:--disable-new-dtags` 生成可覆盖间接依赖的 `DT_RPATH`，
避免默认 `DT_RUNPATH` 无法定位 `libTKDE.so.8.0`。不需要改全局 `LD_LIBRARY_PATH`。
自定义静态 OCCT 的额外依赖可用 `OCCT_EXTRA_LIBRARIES` 指定。

iOS 后续：提供基于对应 iPhoneOS 或 Simulator SDK 的 CMake toolchain，
让 `OCCT_ROOT` 指向相同架构/平台的 static OCCT 安装；device/simulator 分开构建。
设置 `BUILD_SHARED_LIBS=OFF`、`STL2STP_BUILD_CLI=OFF`、`BUILD_TESTING=OFF`。
不要将 Linux 或 macOS desktop OCCT libraries 用于 iOS，也不要把多个 SDK 的库混合链接。
最终 App/XCFramework packaging、OCCT 静态依赖及许可证交付仍需在 Mac 上验证。

## 验证分层

CTest fixture executable 在 build directory 生成单位 cube、two-shells、截断/非法输入及
19,800-face UV sphere；生成器可通过 `--rings` / `--segments` 选择规模。
完整测试还要求 cube STEP 12 faces / merged STEP 6 faces，两个 cube 各自为
shell/solid，IGES 文件结构、STEP read-back、AP214 header 和 exchange 取消回归。
CLI 打印各阶段 ms、输出 bytes，convert 打印 B-Rep topology，STEP convert 自动 read-back。

2026-10-20 已使用真实 OCCT 8.0.1 shared libraries 在 `build/core-linux` 完成
Release 构建及 **25/25 CTest PASS**，编译的是 `exchange.cpp`，没有使用 disabled stub。
完整 Debug + `-Wall -Wextra -Wpedantic -Werror` + UBSan 同样 **25/25 PASS**。
单位 cube STEP/read-back 为 1 solid / 1 shell：关闭 merge 时 12 faces / 18 edges / 8 vertices，
开启 merge 时 6 faces / 12 edges / 8 vertices。两个不相交 cube 为 2 solids / 2 shells；
merged/unmerged 的 read-back 均保留组件与拓扑。IGES 校验 80-column records、各 section
序号及 termination counters，接受 OCCT 的零填充序号；这不是 IGES 几何 read-back。
导出、read-back 与 mesh 取消回归均通过。具体证据见 `docs/core-validation.md`，
已用 OCCT recipe 与 Linux 构建说明见 `docs/build-linux.md`。

已针对 OCCT 8 去除 deprecated `TopTools_IndexedMapOfShape` alias，改用
`NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>`；异常诊断在 OCCT 8
使用 `Standard_Failure::what()`，在 OCCT 7.x 使用原 `GetMessageString()`。
实际编译验证版本为 8.0.1，尚未独立验证 7.9 或 iOS。

依赖不可访问时允许**仅验证 mesh subset**：

```sh
cmake -S core -B build/core-mesh-only -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=g++-10 -DCMAKE_C_COMPILER=gcc-10 -DSTL2STP_WITH_OCCT=OFF
cmake --build build/core-mesh-only
ctest --test-dir build/core-mesh-only --output-on-failure
```

该模式仅供开发诊断，明确 warning，不执行 OCCT tests，不提供 install target；
exchange API 返回 `STL2STP_ERROR_OCCT`。其通过不能替代完整构建/全部 CTest 验收。

## 看 STEP：`stl2stp_scene_*`

把 STEP 文件变成可显示的数据：每个零件的三角形、法向、按颜色分段的索引、CAD 边线，以及装配树
（名称、位置、颜色）。单位统一为 mm。完整规则写在 `stl2stp.h` 里，这里只列要点。

```c
stl2stp_scene* scene = stl2stp_scene_create();
/* 后台线程：*/ status = stl2stp_scene_load(scene, path, NULL);  /* 阻塞到读完 */
/* 界面线程，读取期间反复调用：*/
stl2stp_scene_get_info(scene, &info);            /* 阶段、进度、已就绪零件数 */
stl2stp_scene_get_node(scene, i, &node);         /* info.stage >= MESHING 之后可用 */
stl2stp_scene_get_mesh(scene, node.mesh, &mesh); /* NOT_READY = 稍后再问 */
stl2stp_scene_destroy(scene);
```

- **线程**：只有 `load` 阻塞，其余函数立即返回，可在任何线程调用，读取期间也可以。一个 scene 只读一个文件。
  读 STEP 与 STL 转换共用 OCCT 的全局设置，轮流进行，后来的一方等待。没有回调，界面自己查询。
- **内存**：返回的字符串和数组都归 scene，在 `destroy` 之前一直有效且不变，调用方不要释放。
- **取消**：`cancel` 让 `load` 返回 `ERROR_CANCELLED`，要等 OCCT 走到能停的地方，一般不到 1 秒。界面要马上离开时
  直接 `destroy`：读取期间允许调用，立即返回，内存在 `load` 返回时释放；之后不能再用这个 scene 和它给出的指针。
- **返回码**：`OK`；`WARNING_PARTIAL` 表示能看，但缺了面、零件、颜色或外部文件，数量在 `info` 里；其余为错误。
  新增 `ERROR_TRUNCATED`（-9，文件不完整）、`ERROR_TOO_LARGE`（-10，超过文件大小或三角形上限）、
  `ERROR_NOT_READY`（-11，还没读到这里）。`stl2stp_scene_error` 给出英文说明，界面应按返回码写自己的文案。
- **上限**：`max_file_bytes`、`max_memory_bytes`、`max_triangles`。内存每 50 ms 查一次，可能短暂超出；
  iOS 上不填时自动取“当前占用 + 系统剩余的 70%”。
- **单位**：`length_unit` 为空表示文件没写单位，按 mm 处理，界面应提示。
- **尺寸**：`minimum` / `maximum` 沿模型坐标轴；读完之前是估计值；`has_curved_faces` 为 1 时曲面用平面三角形近似，
  尺寸略小于真实值。
- **坏文件**：OCCT 遇到坏引用会直接崩溃，所以先检查再转换：坏的面去掉并计数，结构坏了就拒绝。检查范围包括注释和
  括号、样条的次数和控制点数、文件自带三角形的序号；OCCT 转换时丢掉的面和零件也计入缺失数。仍不能保证覆盖所有情况，
  应用应记住正在打开的文件，并在 `info.activity` 长时间不变时让用户放弃。
- **装配上限**：转换之前先数。超过 200,000 个零件实例返回 `ERROR_TOO_LARGE`，嵌套超过 200 层返回 `ERROR_FORMAT`。
- **外部文件**：文件里引用的其他文件从不打开，只计数（`external_files_missing`：在这里没有形状的零件用到的文件个数，给完整零件附带的图纸、说明不算）；零件全在外部文件里时返回 `ERROR_EMPTY`。
- **停不下来的读取**：取消或 `destroy` 之后，如果 OCCT 超过 20 秒还没停，等着的转换或读取返回 `ERROR_BUSY`（-12），
  不再无限等待；那次读取真的结束后自动恢复，否则需要重启应用。
- **越界检查**：iOS 的 OCCT 构建保留 OCCT 自己的下标检查，当最后一道防线：多数越界会变成错误，而不是崩溃。

测试：`stl2stp.step_viewer_files`、`_damage`、`_random`（`core/tests/step/`），包含曾经崩溃、卡死或漏报的文件（都由脚本生成），1500 个固定种子的随机损坏文件
（引用、数字、注释、外部引用、文件自带三角形、样条），以及把几个小文件里的引用、数字和列表逐个改坏。
