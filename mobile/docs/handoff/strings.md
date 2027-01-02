# 界面文案全表（自动生成，请勿手改）

> 由 `python3 app/tool/gen_ui_docs.py` 从 `app/assets/i18n/{zh,en,app_zh,app_en}.json` 生成，共 464 个键（设计稿表 177 + App 专用 287）。
> “使用位置”是 `app/lib` 里以字符串字面量出现该键的文件；`preset.${p.name}`、`help.$id.title`、`converting.stage.${st.name}` 这类拼接键标为“动态键”。“—”表示没有直接引用：多数是设计稿为 iOS 原生分享面板等预留的文案，或通过 `${i + 1}` 之类表达式拼出的键（如 `onboarding.2.step1..3`）。

改文案：设计稿表改 `design/ui/strings_*.json` 后运行 `app/tool/sync_strings.sh`；App 专用表改 `app/tool/app_strings.py` 后运行 `python3 tool/app_strings.py`；最后重新运行本脚本。详见 [recipes.md R2](recipes.md#r2-新增或修改一条界面文案)。

## 设计稿文案表（zh.json / en.json，来源 design/ui）

| 键 | 中文 | English | 使用位置 |
|---|---|---|---|
| `a11y.progress` | 转换进度 {pct}% | Conversion progress {pct}% | — |
| `a11y.viewer` | 3D 预览，{name}，可旋转缩放 | 3D preview of {name}, rotatable and zoomable | screens/preview_screen.dart |
| `advanced.merge` | 合并共面 | Merge Coplanar Faces | screens/preview_screen.dart |
| `advanced.merge.desc` | 把同一平面上的三角形合成一个面，平面多的零件文件明显变小 | Merges triangles on the same plane; much smaller files for flat parts | screens/preview_screen.dart |
| `advanced.meta` | 文件信息（可选） | File Info (Optional) | screens/preview_screen.dart |
| `advanced.meta.author` | 作者 | Author | screens/batch_screen.dart, screens/preview_screen.dart（动态键） |
| `advanced.meta.desc` | 写入文件头，在 CAD 软件的文件属性里可以看到。默认留空。 | Written to the file header and shown in CAD file properties. Empty by default. | screens/preview_screen.dart, screens/batch_screen.dart（动态键） |
| `advanced.meta.description` | 描述 | Description | screens/batch_screen.dart, screens/preview_screen.dart（动态键） |
| `advanced.meta.iges_warn` | IGES 只支持英文字符，中文等字符会被去掉 | IGES supports English (ASCII) characters only; others will be removed | screens/preview_screen.dart, screens/batch_screen.dart（动态键） |
| `advanced.meta.org` | 单位 / 公司 | Organization | screens/batch_screen.dart, screens/preview_screen.dart（动态键） |
| `advanced.meta.placeholder` | 留空 | Empty | screens/batch_screen.dart, screens/preview_screen.dart, screens/settings_screen.dart |
| `advanced.meta.product` | 产品名称 | Product | screens/batch_screen.dart, screens/preview_screen.dart（动态键） |
| `advanced.mode` | 转换模式 | Mode | screens/preview_screen.dart |
| `advanced.mode.original` | 原版 | Original | screens/preview_screen.dart |
| `advanced.mode.original.desc` | 按共享边直接拼接，速度快 | Joins faces along shared edges, fast | screens/preview_screen.dart（动态键） |
| `advanced.mode.sewing` | 缝合 | Sewing | screens/preview_screen.dart |
| `advanced.mode.sewing.desc` | 把相邻面缝合成实体，更严谨，约慢一倍；模型含多个零件时推荐 | Sews faces into a solid; stricter, ~2× slower; recommended for multiple parts | screens/preview_screen.dart（动态键） |
| `advanced.reset` | 恢复默认 | Restore Defaults | screens/preview_screen.dart |
| `advanced.simplify` | 减少面数 | Reduce Faces | screens/preview_screen.dart |
| `advanced.simplify.desc` | 面数越少，文件越小、转换越快，细节会略有损失 | Fewer faces = smaller file and faster conversion, with slight loss of detail | screens/preview_screen.dart |
| `advanced.simplify.keep` | 保留 {pct}%（约 {faces} 面） | Keep {pct}% (about {faces} faces) | screens/preview_screen.dart |
| `advanced.title` | 高级设置 | Advanced | screens/preview_screen.dart |
| `advanced.verify` | 导出后校验 | Verify After Export | screens/preview_screen.dart |
| `advanced.verify.desc` | 重新读取导出的文件，确认能正常打开 | Re-reads the exported file to make sure it opens | screens/preview_screen.dart |
| `advanced.verify.iges_na` | IGES 暂不支持校验 | Verification is not available for IGES | screens/preview_screen.dart |
| `app.name` | STEP查看器 | STEP Viewer | app.dart, screens/licenses_screen.dart |
| `app.tagline` | 查看 STEP 模型，也能把 STL 转成 STEP / IGES | View STEP models, and convert STL to STEP or IGES | screens/home_screen.dart |
| `cancel.confirm.body` | 当前进度不会保留。 | Progress will be lost. | screens/converting_screen.dart |
| `cancel.confirm.no` | 继续转换 | Keep Converting | screens/converting_screen.dart |
| `cancel.confirm.title` | 确定要取消吗？ | Cancel conversion? | screens/converting_screen.dart |
| `cancel.confirm.yes` | 取消转换 | Cancel Conversion | screens/converting_screen.dart |
| `common.back` | 返回 | Back | screens/error_screen.dart, step/step_screen.dart |
| `common.cancel` | 取消 | Cancel | screens/flow.dart, screens/history_screen.dart, screens/memory_dialog.dart, screens/settings_screen.dart, step/step_screen.dart |
| `common.close` | 关闭 | Close | step/step_parts_panel.dart, step/step_screen.dart |
| `common.done` | 完成 | Done | screens/done_screen.dart, screens/home_screen.dart |
| `common.example` | 示例 | Example | — |
| `common.learn_more` | 了解更多 | Learn More | — |
| `common.next` | 下一步 | Next | screens/onboarding_screen.dart |
| `common.ok` | 好 | OK | screens/flow.dart, screens/home_screen.dart, screens/settings_screen.dart |
| `common.retry` | 重试 | Try Again | screens/error_screen.dart |
| `common.skip` | 跳过 | Skip | screens/onboarding_screen.dart |
| `common.start` | 开始使用 | Get Started | screens/onboarding_screen.dart |
| `convert.button` | 转换为 {fmt} | Convert to {fmt} | screens/preview_screen.dart |
| `converting.cancel` | 取消转换 | Cancel Conversion | screens/converting_screen.dart |
| `converting.elapsed` | 已用 {t} | Elapsed {t} | screens/converting_screen.dart |
| `converting.keep_open` | 请保持 App 在前台，切到后台可能会中断 | Keep the app open; switching away may interrupt conversion | screens/converting_screen.dart |
| `converting.stage.build` | 生成 CAD 面 | Building CAD faces | screens/converting_screen.dart（动态键） |
| `converting.stage.read` | 读取模型 | Reading model | screens/converting_screen.dart（动态键） |
| `converting.stage.simplify` | 减少面数 | Reducing faces | screens/converting_screen.dart（动态键） |
| `converting.stage.verify` | 校验文件 | Verifying file | screens/converting_screen.dart（动态键） |
| `converting.stage.write` | 写入文件 | Writing file | screens/converting_screen.dart（动态键） |
| `converting.title` | 正在转换 | Converting | screens/converting_screen.dart |
| `done.another` | 再转一个 | Convert Another | screens/done_screen.dart |
| `done.faces` | CAD 面 | CAD Faces | screens/done_screen.dart |
| `done.partial` | 文件里有残缺或面积为零的三角形，已跳过 | Incomplete or zero-area triangles in the file were skipped | screens/done_screen.dart |
| `done.save` | 存到“文件” | Save to Files | screens/done_screen.dart |
| `done.share` | 分享… | Share… | screens/done_screen.dart |
| `done.size` | 文件大小 | File Size | screens/done_screen.dart |
| `done.solids` | 实体 | Solids | screens/done_screen.dart |
| `done.target_not_reached` | 无法再减少，已减到 {faces} 面 | Could not reduce further; reduced to {faces} faces | screens/done_screen.dart |
| `done.time` | 用时 | Time | screens/done_screen.dart |
| `done.tip_pc` | 发到电脑：Mac 可用隔空投送；也可以存到“文件”里的 iCloud 云盘 | To your computer: use AirDrop for a Mac, or save to iCloud Drive in Files | screens/done_screen.dart |
| `done.title` | 转换完成 | Conversion Complete | screens/done_screen.dart |
| `done.verify_off` | 未校验 | Not verified | screens/done_screen.dart |
| `done.verify_ok` | 校验通过，导出的文件可以重新读取 | Verified: the exported file was read back | screens/done_screen.dart |
| `error.cancelled.action` | 回到预览 | Back to Preview | screens/error_screen.dart |
| `error.cancelled.body` | 转换已取消，没有生成文件。 | Conversion was cancelled. No file was created. | screens/error_screen.dart（动态键） |
| `error.cancelled.title` | 已取消 | Cancelled | screens/error_screen.dart（动态键） |
| `error.choose_other` | 换一个文件 | Choose Another File | screens/error_screen.dart |
| `error.copy_details` | 复制错误详情 | Copy Error Details | screens/error_screen.dart |
| `error.empty.body` | 文件能打开，但里面没有可以转换的三角形。 | The file opened but contains no triangles that can be converted. | screens/error_screen.dart（动态键） |
| `error.empty.title` | 模型里没有可用的面 | No usable faces | screens/batch_screen.dart, screens/error_screen.dart（动态键） |
| `error.format.body` | 它不是有效的 STL 文件，或者已经损坏。请确认导出时选的是 STL 格式。 | It isn’t a valid STL file or it’s damaged. Make sure it was exported as STL. | screens/error_screen.dart（动态键） |
| `error.format.title` | 无法读取这个文件 | Can’t read this file | screens/batch_screen.dart, screens/error_screen.dart（动态键） |
| `error.generic.body` | 出现了意外错误（代码 {code}）。 | An unexpected error occurred (code {code}). | screens/error_screen.dart（动态键） |
| `error.generic.title` | 转换失败 | Conversion failed | screens/batch_screen.dart, screens/error_screen.dart（动态键） |
| `error.io.body` | 存储空间可能不足，请清理后重试。 | Storage may be full. Free up space and try again. | screens/error_screen.dart（动态键） |
| `error.io.title` | 无法保存文件 | Can’t save the file | screens/error_screen.dart（动态键） |
| `error.memory.action` | 减到 50% 再试 | Reduce to 50% and Retry | screens/error_screen.dart |
| `error.memory.body` | 转换时设备内存不够用了。可以减少面数，或关闭其他 App 后重试。 | The device ran out of memory. Reduce faces or close other apps and try again. | screens/error_screen.dart（动态键） |
| `error.memory.title` | 内存不足 | Not enough memory | screens/batch_screen.dart, screens/error_screen.dart（动态键） |
| `error.too_big.action` | 减少面数后再转换 | Reduce Faces and Convert | screens/error_screen.dart |
| `error.too_big.body` | 这个模型有 {faces} 个面，超过了这台设备能处理的上限（约 {limit} 面）。请先减少面数。 | This model has {faces} faces, above this device’s limit (about {limit}). Reduce faces first. | screens/error_screen.dart（动态键） |
| `error.too_big.title` | 模型太大 | Model too large | screens/error_screen.dart（动态键） |
| `estimate.line` | 预计用时{time}，文件约 {size} | Est. {time}, about {size} | screens/preview_screen.dart |
| `estimate.minutes` | 约 {n} 分钟 | about {n} min | — |
| `estimate.note` | 估算值，实际以设备为准 | Estimate only; varies by device | screens/preview_screen.dart |
| `estimate.seconds` | 约 {n} 秒 | about {n} s | — |
| `estimate.under_1s` | 不到 1 秒 | under 1 s | core/estimate.dart |
| `export.format` | 导出格式 | Export Format | screens/preview_screen.dart |
| `export.format.iges` | IGES | IGES | screens/preview_screen.dart |
| `export.format.iges.desc` | 较老的格式，对方只认 IGES 时再用 | Older format; use it when the other side needs IGES | screens/preview_screen.dart |
| `export.format.step` | STEP | STEP | screens/preview_screen.dart |
| `export.format.step.desc` | 通用 CAD 格式，封闭的模型打开后是实体，推荐 | Universal CAD format; closed models open as a solid. Recommended | screens/preview_screen.dart |
| `history.clear` | 清空记录 | Clear History | screens/history_screen.dart |
| `history.delete` | 删除 | Delete | widgets/history_list.dart |
| `history.empty` | 还没有转换记录 | No conversions yet | screens/history_screen.dart |
| `history.missing` | 文件已不存在 | File no longer exists | screens/home_screen.dart |
| `history.note` | 记录和文件只保存在本机，删除 App 后会一起删除 | History and files stay on this device and are removed with the app | screens/history_screen.dart |
| `history.reshare` | 再次分享 | Share Again | — |
| `history.title` | 转换记录 | History | screens/history_screen.dart, screens/home_screen.dart |
| `home.drop_hint` | 或把 STL 文件拖到这里 | or drop an STL file here | — |
| `home.empty.body` | 转换过的文件会显示在这里，方便再次分享。 | Converted files appear here so you can share them again. | screens/home_screen.dart |
| `home.empty.title` | 还没有转换记录 | No conversions yet | screens/home_screen.dart |
| `home.import` | 导入 STL 文件 | Import STL File | screens/home_screen.dart |
| `home.import_hint` | 支持 ASCII 和二进制 STL | ASCII and binary STL supported | screens/home_screen.dart |
| `home.other_ways` | 怎么导入 STL？ | How do I import an STL? | screens/home_screen.dart |
| `home.recent` | 最近转换 | Recent | screens/home_screen.dart |
| `home.see_all` | 全部 | See All | screens/home_screen.dart |
| `home.settings` | 设置 | Settings | screens/home_screen.dart |
| `home.title` | STEP查看器 | STEP Viewer | screens/home_screen.dart |
| `import.help.files` | 文件在微信或 QQ 里？在聊天中打开它，点右上角“…”，选“用其他应用打开”，再选“存储到‘文件’”，然后按上面的步骤导入。 | If the STL is in another app, such as Mail, use Share, then Save to Files. | screens/home_screen.dart |
| `import.help.step1` | 先把 STL 存到“文件”App | Save the STL to the Files app | screens/home_screen.dart（动态键） |
| `import.help.step2` | 回到这里，点“导入 STL 文件” | Come back here and tap Import STL File | screens/home_screen.dart（动态键） |
| `import.help.step3` | 在“文件”里选中这个 STL | Pick the STL in Files | screens/home_screen.dart（动态键） |
| `import.help.title` | 从“文件”导入 | Import from Files | screens/home_screen.dart |
| `import.loading` | 正在读取模型… | Reading model… | screens/flow.dart |
| `licenses.core.license` | Apache License 2.0 | Apache License 2.0 | screens/licenses_screen.dart |
| `licenses.core.name` | STEP查看器和 stl2stp-core | STEP Viewer and stl2stp-core | screens/licenses_screen.dart |
| `licenses.occt.license` | GNU LGPL 2.1，附 Open CASCADE 例外条款 1.0 版 | GNU LGPL 2.1 with the Open CASCADE exception, version 1.0 | screens/licenses_screen.dart |
| `licenses.occt.name` | Open CASCADE Technology (OCCT) 8.0.1 | Open CASCADE Technology (OCCT) 8.0.1 | screens/licenses_screen.dart |
| `licenses.occt.notice` | 本 App 使用了 Open CASCADE Technology 软件库（© Open CASCADE SAS）。该库按 GNU 宽通用公共许可证（LGPL）2.1 版发布，并附 Open CASCADE 例外条款。本 App 使用未经修改的 8.0.1 版源代码，静态链接。 | This app uses the Open CASCADE Technology library (© Open CASCADE SAS). The library is distributed under the GNU Lesser General Public License (LGPL) version 2.1 with the Open CASCADE exception. This app uses the unmodified 8.0.1 source, linked statically. | screens/licenses_screen.dart |
| `licenses.title` | 开源许可 | Open Source Licenses | screens/licenses_screen.dart |
| `onboarding.1.body` | 转动、缩放模型，点一下零件就能看尺寸。也能把 STL 转成 STEP 或 IGES；输出保留网格分面，不会重建原始设计历史或参数化特征。 | Turn and zoom the model, and tap a part to see its size. You can also convert STL to STEP or IGES. The output follows the mesh facets. It does not reconstruct the original design history or parametric features. | screens/onboarding_screen.dart |
| `onboarding.1.title` | 随时打开 STEP 文件查看 | View STEP files anywhere | screens/onboarding_screen.dart |
| `onboarding.2.privacy` | 文件在本机处理，不会自动上传你的模型。 | Files are processed on your device. Your models are not uploaded automatically. | screens/onboarding_screen.dart |
| `onboarding.2.step1` | 看 STEP：点“打开 STEP”，选 .step 或 .stp 文件 | View STEP: tap Open STEP File and pick a .step or .stp file | screens/onboarding_screen.dart（动态键） |
| `onboarding.2.step2` | 转 STL：点“导入 STL 文件”，默认设置就能用 | Convert STL: tap Import STL File; defaults just work | screens/onboarding_screen.dart（动态键） |
| `onboarding.2.step3` | 分享或存储：发到电脑或存到“文件” | Share or save: send to your computer or Files | screens/onboarding_screen.dart（动态键） |
| `onboarding.2.title` | 怎么用 | How it works | screens/onboarding_screen.dart |
| `preset.custom` | 自定义 | Custom | screens/preview_screen.dart, screens/batch_screen.dart, screens/settings_screen.dart（动态键） |
| `preset.recommended` | 推荐 | Recommended | screens/batch_screen.dart, screens/preview_screen.dart, screens/settings_screen.dart（动态键） |
| `preset.recommended.desc` | 速度快，适合大多数零件 | Fast, fits most parts | screens/preview_screen.dart（动态键） |
| `preset.smaller` | 文件更小 | Smaller File | screens/batch_screen.dart, screens/preview_screen.dart, screens/settings_screen.dart（动态键） |
| `preset.smaller.desc` | 减面 50%，合并共面 | 50% fewer faces, merge flat areas | screens/preview_screen.dart（动态键） |
| `preset.strict` | 更严格 | Stricter | screens/batch_screen.dart, screens/preview_screen.dart, screens/settings_screen.dart（动态键） |
| `preset.strict.desc` | 缝合成实体，多个零件时选它，约慢一倍 | Sewn solid, best for multiple parts, ~2× slower | screens/preview_screen.dart（动态键） |
| `preset.title` | 转换方式 | Conversion | screens/preview_screen.dart, screens/batch_screen.dart, screens/settings_screen.dart（动态键） |
| `preview.format.ascii` | ASCII STL | ASCII STL | screens/preview_screen.dart |
| `preview.format.binary` | 二进制 STL | Binary STL | screens/preview_screen.dart |
| `preview.gesture_hint` | 单指旋转 · 双指缩放 · 双击复位 | Drag to rotate · Pinch to zoom · Double-tap to reset | screens/preview_screen.dart |
| `preview.replace` | 换一个文件 | Choose Another File | screens/preview_screen.dart |
| `preview.reset_view` | 复位视角 | Reset View | screens/preview_screen.dart |
| `preview.stats.file_size` | 文件大小 | File Size | screens/preview_screen.dart |
| `preview.stats.size` | 尺寸 | Size | screens/preview_screen.dart |
| `preview.stats.triangles` | 三角面 | Triangles | screens/preview_screen.dart |
| `preview.stats.unit_note` | STL 不带单位，尺寸按文件中的数值显示（通常是 mm） | STL has no units; sizes are shown as stored (usually mm) | screens/preview_screen.dart |
| `preview.stats.vertices` | 顶点 | Vertices | screens/preview_screen.dart |
| `preview.wireframe` | 显示网格线 | Show Wireframe | screens/preview_screen.dart |
| `settings.about` | 关于 | About | screens/settings_screen.dart |
| `settings.about.engine` | 转换引擎：stl2stp-core，基于 Open CASCADE Technology | Engine: stl2stp-core, built on Open CASCADE Technology | screens/settings_screen.dart |
| `settings.about.feedback` | 意见反馈 | Feedback | — |
| `settings.about.licenses` | 开源许可 | Open Source Licenses | screens/settings_screen.dart |
| `settings.about.privacy` | 隐私 | Privacy | — |
| `settings.about.privacy.value` | 在本机转换，不会自动上传 | Converted on this device, not uploaded automatically | screens/settings_screen.dart |
| `settings.about.version` | 版本 | Version | screens/settings_screen.dart |
| `settings.appearance` | 外观 | Appearance | screens/settings_screen.dart |
| `settings.appearance.dark` | 深色 | Dark | screens/settings_screen.dart |
| `settings.appearance.light` | 浅色 | Light | screens/settings_screen.dart |
| `settings.appearance.system` | 跟随系统 | System | screens/settings_screen.dart |
| `settings.clear_history` | 清空转换记录 | Clear Conversion History | screens/settings_screen.dart |
| `settings.default_format` | 默认格式 | Default Format | screens/settings_screen.dart |
| `settings.default_meta` | 默认文件信息 | Default File Info | screens/settings_screen.dart |
| `settings.default_meta.value` | 未设置 | Not set | screens/settings_screen.dart |
| `settings.default_preset` | 默认方式 | Default Preset | screens/settings_screen.dart |
| `settings.defaults` | 默认转换设置 | Default Conversion | screens/settings_screen.dart |
| `settings.language` | 语言 | Language | screens/settings_screen.dart |
| `settings.language.value` | 跟随系统 | System | screens/settings_screen.dart |
| `settings.purchase` | 购买 | Purchase | screens/settings_screen.dart |
| `settings.purchase.restore` | 恢复购买 | Restore Purchases | screens/settings_screen.dart |
| `settings.purchase.status` | 当前版本 | Current Plan | screens/settings_screen.dart |
| `settings.purchase.upgrade` | 解锁完整版 | Unlock Full Version | — |
| `settings.title` | 设置 | Settings | screens/settings_screen.dart |
| `warn.iges.surfaces` | 封闭的模型会写成实体，不封闭的写成曲面。有些 CAD 软件打开 IGES 时仍只显示曲面，需要实体时建议选 STEP。 | Closed models are written as solids, open ones as surfaces. Some CAD programs still show IGES as surfaces only, so choose STEP if you need a solid. | screens/preview_screen.dart |
| `warn.large.action` | 减到 50% | Reduce to 50% | screens/preview_screen.dart |
| `warn.large.body` | 有 {faces} 个面，转成 STEP 预计约 {size}、需要{time}。建议先减少面数。 | {faces} faces. STEP output is estimated at {size} and {time}. Consider reducing faces first. | screens/preview_screen.dart |
| `warn.large.title` | 模型较大 | Large model | — |

## App 专用文案表（app_zh.json / app_en.json，来源 tool/app_strings.py）

| 键 | 中文 | English | 使用位置 |
|---|---|---|---|
| `batch.add_more` | 继续添加 | Add more | screens/batch_screen.dart |
| `batch.cancel` | 停止 | Stop | screens/batch_screen.dart |
| `batch.cancel.body` | 正在转换的文件不会保留，已完成的文件会保留，其余文件不会转换。 | The file being converted is discarded. Finished files are kept and the rest will not be converted. | screens/batch_screen.dart |
| `batch.cancel.no` | 继续转换 | Keep Converting | screens/batch_screen.dart |
| `batch.cancel.title` | 停止批量转换？ | Stop the batch? | screens/batch_screen.dart |
| `batch.cancel.yes` | 停止 | Stop | screens/batch_screen.dart |
| `batch.count` | {n} 个文件 | {n} files | screens/batch_screen.dart |
| `batch.entry` | 选择多个 STL 文件 | Select multiple STL files | screens/home_screen.dart |
| `batch.entry.pro` | Pro | Pro | widgets/pro_card.dart |
| `batch.faces` | {faces} 个面 | {faces} faces | screens/batch_screen.dart |
| `batch.finish` | 完成 | Done | screens/batch_screen.dart |
| `batch.format` | 格式 | Format | screens/batch_screen.dart |
| `batch.meta` | 文件信息（可选） | File info (optional) | screens/batch_screen.dart |
| `batch.none_ready` | 没有可转换的文件 | No files can be converted | screens/batch_screen.dart |
| `batch.picker_note` | 系统选择器不可用，请输入路径，可重复添加。 | The system picker is unavailable. Enter a path; you can add more than one. | screens/flow.dart |
| `batch.preset` | 预设 | Preset | screens/batch_screen.dart |
| `batch.progress` | 第 {k} / {n} 个 | File {k} of {n} | screens/batch_screen.dart |
| `batch.reading` | 正在读取文件信息… | Reading file info… | screens/batch_screen.dart |
| `batch.settings` | 整批共用设置 | Settings for all files | screens/batch_screen.dart |
| `batch.share_all` | 分享全部 | Share all | screens/batch_screen.dart |
| `batch.skip.faces` | 面数超过上限，请单独转换并减面。 | Too many faces. Convert it on its own and reduce faces. | batch/batch_runner.dart |
| `batch.skip.memory` | 内存不足，请单独转换并减面。 | Not enough memory. Convert it on its own and reduce faces. | batch/batch_runner.dart |
| `batch.start` | 开始转换 {n} 个文件 | Convert {n} files | screens/batch_screen.dart |
| `batch.state.done` | 完成 | Done | screens/batch_screen.dart（动态键） |
| `batch.state.failed` | 失败 | Failed | screens/batch_screen.dart（动态键） |
| `batch.state.notRun` | 未运行 | Not run | screens/batch_screen.dart（动态键） |
| `batch.state.running` | 转换中 | Converting | screens/batch_screen.dart |
| `batch.state.skipped` | 已跳过 | Skipped | screens/batch_screen.dart |
| `batch.state.waiting` | 等待 | Waiting | screens/batch_screen.dart（动态键） |
| `batch.stop.background` | App 在后台停留太久，已停止。 | Stopped: the app stayed in the background too long. | — |
| `batch.stop.cancelled` | 已停止 | Stopped | — |
| `batch.stop.cleanup` | 已停止：上一次转换占用的内存没有释放。请关闭 App 后重新打开再试。 | Stopped: the last conversion did not release its memory. Close the app, open it again and retry. | — |
| `batch.stop.entitlement` | Pro 状态已变化，已停止。 | Stopped: your Pro status changed. | screens/converting_screen.dart |
| `batch.stop.memory` | 系统内存紧张，已停止。 | Stopped: the system ran low on memory. | — |
| `batch.summary` | 成功 {done} · 失败 {failed} · 跳过 {skipped} · 未运行 {notRun} | Done {done} · Failed {failed} · Skipped {skipped} · Not run {notRun} | screens/batch_screen.dart |
| `batch.title` | 批量转换 | Batch conversion | screens/batch_screen.dart |
| `batch.too_many` | 一次最多 {max} 个文件，已选取前 {max} 个。 | A batch holds up to {max} files. The first {max} were kept. | screens/batch_screen.dart |
| `batch.unreadable` | 无法读取 | Can’t read | screens/batch_screen.dart |
| `error.busy.body` | 上一次转换占用的内存还没有释放，这次转换没有开始。请稍等再试；如果一直这样，请关闭 App 后重新打开。 | Its memory has not been released yet, so this conversion did not start. Wait a moment and try again. If this keeps happening, close the app and open it again. | screens/error_screen.dart（动态键） |
| `error.busy.title` | 上一次转换还在收尾 | The last conversion is still cleaning up | screens/error_screen.dart（动态键） |
| `error.free_limit.action` | 返回设置 | Back to Settings | screens/error_screen.dart |
| `error.free_limit.body` | 减面后模型仍有 {faces} 个面，免费版最多转换 {limit} 个面。没有生成文件。请进一步减少面数，或升级 Pro。 | After reducing, the model still has {faces} faces. Free conversion covers up to {limit}. No file was written. Reduce further, or get Pro. | screens/error_screen.dart（动态键） |
| `error.free_limit.title` | 简化后仍超过免费上限 | Still over the free limit after reducing | screens/error_screen.dart（动态键） |
| `error.restart.body` | 之前打开的 STEP 文件还在读取，停不下来，转换要等它结束。请完全关闭 App 再打开，然后重新转换。 | A STEP file you opened earlier is still being read and cannot be stopped, so the conversion cannot start. Close the app completely, open it again and convert once more. | screens/error_screen.dart（动态键） |
| `error.restart.title` | 请重新启动 App | Restart the app | screens/error_screen.dart（动态键） |
| `est.range_minutes` | 约 {lo}–{hi} 分钟 | {lo}–{hi} min | core/estimate.dart |
| `est.range_seconds` | 约 {lo}–{hi} 秒 | {lo}–{hi} s | core/estimate.dart |
| `est.range_seconds_minutes` | 约 {lo} 秒–{hi} 分钟 | {lo} s–{hi} min | core/estimate.dart |
| `help.estimate.body` | 按面数和所选设置估算，给出一个范围。实际用时取决于设备性能和模型形状；“合并共面”能让平面多的零件变得更小，所以范围会更宽。 | Estimated from the face count and settings, shown as a range. Actual time depends on the device and the shape. Merging coplanar faces shrinks flat-faced parts a lot, so the range is wider. | screens/help_screen.dart（动态键） |
| `help.estimate.title` | 预计用时和大小 | Time and size estimates | screens/help_screen.dart（动态键） |
| `help.faq.a1` | 先看完成页。如果提示“模型不封闭”，说明 STL 有破洞，只能导出曲面，可以先在建模软件里修补，或试试“更严格”。如果没有这个提示、导出的是 IGES，文件里写的是实体，但有些 CAD 软件会把 IGES 当曲面打开，可以在 CAD 里缝合，或改用 STEP。 | Check the done screen first. If it says the model is open, the STL has holes and can only be exported as surfaces: repair the mesh, or try Stricter. If it does not and you exported IGES, the file does contain a solid, but some CAD programs open IGES as surfaces: sew them in CAD, or use STEP. | screens/help_screen.dart（动态键） |
| `help.faq.a2` | 原版模式会把所有零件放进同一个实体里。选“更严格”（缝合模式），每个零件会成为独立的实体。 | Original mode puts all parts into one solid. Choose Stricter (Sewing) to get one solid per part. | screens/help_screen.dart（动态键） |
| `help.faq.a3` | STEP 是文本格式，每个三角形面要写好几十行。打开“合并共面”或减少面数能明显变小。 | STEP is text and each triangle face takes dozens of lines. Merge coplanar faces or reduce faces. | screens/help_screen.dart（动态键） |
| `help.faq.a4` | 面数很多时设备内存可能不够。App 会在开始前按面数估算内存，不够时提醒或建议先减少面数；转换中系统提示内存紧张时，会安全停止，不会留下损坏的文件。切到其他 App 时转换还能继续一小段时间（一般约半分钟），大模型请保持 App 在前台。 | Very large meshes can run out of memory. Before starting, the app estimates the memory from the face count and warns or suggests reducing faces. If the system reports memory pressure during a conversion, it stops cleanly without leaving a broken file. After switching to another app the conversion keeps running for a short while (usually about half a minute); keep the app open for large models. | screens/help_screen.dart（动态键） |
| `help.faq.a5` | IGES 只支持英文字符，中文等字符会被去掉；需要中文请导出 STEP。 | IGES supports English characters only. Other characters are removed. Use STEP to keep them. | screens/help_screen.dart（动态键） |
| `help.faq.a6` | 完成页点“分享…”，用隔空投送发到 Mac，或用邮件发送；也可以点“存到‘文件’”，存进 iCloud 云盘，再在电脑上打开。 | On the done screen tap Share… to send it to a Mac with AirDrop or by email. Or tap Save to Files, choose iCloud Drive, and open it on your computer. | screens/help_screen.dart（动态键） |
| `help.faq.q1` | 为什么 CAD 里打开是一堆曲面，不是实体？ | Why does it open as surfaces, not a solid? | screens/help_screen.dart（动态键） |
| `help.faq.q2` | 一个文件里有好几个零件怎么办？ | The file contains several parts | screens/help_screen.dart（动态键） |
| `help.faq.q3` | 文件为什么这么大？ | Why is the file so big? | screens/help_screen.dart（动态键） |
| `help.faq.q4` | 转换很慢或中途退出？ | Conversion is slow or the app quits | screens/help_screen.dart（动态键） |
| `help.faq.q5` | IGES 里写的中文作者名不见了？ | Chinese text disappeared from IGES file info | screens/help_screen.dart（动态键） |
| `help.faq.q6` | 怎么把文件传到电脑？ | How do I get the file onto my computer? | screens/help_screen.dart（动态键） |
| `help.faq.title` | 常见问题 | FAQ | screens/help_screen.dart |
| `help.formats.body` | 转换：导入 STL 网格模型，ASCII 和二进制两种都支持（3D 打印、扫描、建模软件常用的导出格式），导出 STEP（.step）或 IGES（.igs），两者都能被 SolidWorks、Creo、NX、Fusion 360、FreeCAD 等 CAD 软件打开。<br>查看：STEP 文件（.step、.stp）。 | Convert: STL mesh files, both ASCII and binary (the usual export of 3D-printing, scanning and modelling tools), to STEP (.step) or IGES (.igs). Both open in SolidWorks, Creo, NX, Fusion 360, FreeCAD and other CAD software.<br>View: STEP files (.step, .stp). | screens/help_screen.dart（动态键） |
| `help.formats.title` | 支持哪些文件 | Supported files | screens/help_screen.dart（动态键） |
| `help.merge.body` | STL 里一个平面往往由很多三角形组成。打开“合并共面”后，同一平面上的三角形会合成一个 CAD 面：平面多的零件（机加工件、钣金、外壳）文件能小一半以上，在 CAD 里选面、测量也更方便；曲面多的模型（雕塑、扫描件）几乎没有变化，只会多花一点时间。 | In STL one flat face is usually many triangles. With merging on, triangles on the same plane become one CAD face. Parts with many flat faces (machined parts, sheet metal, housings) often shrink by half or more and are easier to select and measure in CAD. Curvy models (sculptures, scans) barely change and just take a little longer. | screens/help_screen.dart（动态键） |
| `help.merge.title` | 合并共面 | Merge coplanar faces | screens/help_screen.dart（动态键） |
| `help.meta.body` | 作者、单位、产品名称、描述会写进文件头，在 CAD 的文件属性里能看到，默认都留空。时间戳自动写当前的 UTC 时间。 | Author, organization, product and description are written into the file header and show up in CAD file properties. All empty by default. The timestamp is the current UTC time. | screens/help_screen.dart（动态键） |
| `help.meta.title` | 文件信息 | File info | screens/help_screen.dart（动态键） |
| `help.mode.body` | 原版模式：按三角形共享的边直接拼成一个壳和一个实体，速度快。<br>缝合模式：先把每个三角形变成面，再按容差缝合，能处理稍有缝隙的模型，也能把多个零件分别变成实体，但更慢、更耗内存。 | Original: builds one shell and one solid directly from shared triangle edges. Fast.<br>Sewing: turns every triangle into a face and stitches them within a tolerance. Handles small gaps and gives each part its own solid, but is slower and uses more memory. | screens/help_screen.dart（动态键） |
| `help.mode.title` | 原版模式和缝合模式 | Original vs sewing mode | screens/help_screen.dart（动态键） |
| `help.open` | 帮助 | Help | screens/help_screen.dart, screens/home_screen.dart, screens/preview_screen.dart |
| `help.presets.body` | 推荐：用“原版”模式，速度快，适合大多数零件。<br>文件更小：先把面数减到 50%，再把同一平面上的三角形合并成一个面，文件明显变小、CAD 里更流畅，细节略有损失。<br>更严格：用“缝合”模式把相邻面缝成实体，更严谨，通常会慢一些；一个文件里有多个零件、或“推荐”方式转出来不是实体时选它。<br>手动改了高级设置后显示为“自定义”。 | Recommended: “Original” mode. Fast, fine for most parts.<br>Smaller File: reduce faces to 50 %, then merge triangles lying on the same plane into one face. Much smaller files that are smoother in CAD, with slightly less detail.<br>Stricter: “Sewing” mode stitches neighbouring faces into a solid. More rigorous, usually somewhat slower. Use it for files with several parts, or when the recommended result is not a solid.<br>Any manual change in Advanced settings shows as “Custom”. | screens/help_screen.dart（动态键） |
| `help.presets.title` | 三种转换方式 | The three presets | screens/help_screen.dart（动态键） |
| `help.privacy.body` | 导入、查看和转换都在本机进行，App 不会自动上传你的模型或转换结果。从其他 App 打开的 STEP 文件只临时复制一份，关闭后删除。转换结果保存在 App 内，删除 App 时一起删除；你分享或另存出去的文件不受影响。 | Import, viewing and conversion run on your device. The app does not automatically upload your models or results. A STEP file opened from another app is copied temporarily and the copy is deleted when you close it. Results are kept inside the app and are removed with it. Copies you share or save elsewhere are not affected. | screens/help_screen.dart |
| `help.privacy.title` | 隐私 | Privacy | screens/help_screen.dart（动态键） |
| `help.simplify.body` | 每个三角形都会变成一个 CAD 面，面数越多，文件越大、转换越慢，CAD 打开也越卡。减面会在尽量保持形状的前提下合并相邻三角形，比例越低文件越小，但圆角、文字等细节会变粗糙。建议先用 50% 试试；模型超过 20 万面时 App 会主动提醒。 | Every triangle becomes a CAD face. More faces mean bigger files, slower conversion and a sluggish CAD session. Simplifying merges neighbouring triangles while keeping the shape. A lower ratio gives a smaller file but coarser fillets and lettering. Try 50 % first. The app suggests it for models above 200,000 faces. | screens/help_screen.dart（动态键） |
| `help.simplify.title` | 为什么要减少面数 | Why reduce faces? | screens/help_screen.dart（动态键） |
| `help.step_iges.body` | STEP 是现在通用的 CAD 交换格式，封闭的模型转出来是“实体”，推荐优先用它。<br>IGES 是较老的格式，封闭的模型同样写成实体，不封闭的写成曲面。有些 CAD 软件打开 IGES 时仍只显示曲面，需要在 CAD 里缝合；只有对方软件只认 IGES 时再选它。IGES 文件信息只支持英文字符。<br>两种格式都保留网格分面，不会重建原始设计历史或参数化特征；曲面仍由许多小平面组成。 | STEP is the modern exchange format. A closed model becomes a solid, so it is recommended.<br>IGES is older. Closed models are written as solids too, open ones as surfaces. Some CAD programs still show IGES as surfaces that must be sewn. Choose it only if the other side needs IGES. IGES file info supports English characters only.<br>Both keep the mesh facets and do not reconstruct the original design history or parametric features. Curved areas stay made of many small flat faces. | screens/help_screen.dart（动态键） |
| `help.step_iges.title` | STEP 和 IGES 有什么区别 | STEP or IGES? | screens/help_screen.dart（动态键） |
| `help.title` | 使用帮助 | Help | screens/help_screen.dart, screens/settings_screen.dart |
| `help.units.body` | STL 文件不记录单位，App 按文件里的数值原样转换，不做缩放。大多数软件导出 STL 时用毫米，所以 CAD 里打开后通常也是毫米。如果打开后大了或小了 25.4 倍，说明原文件是英寸，在 CAD 里导入时选对单位即可。 | STL files carry no units. The app converts the numbers as they are, without scaling. Most tools export STL in millimetres, so the CAD file is usually in millimetres too. If the part is 25.4 times too big or small, the STL was in inches: pick the right unit when importing into CAD. | screens/help_screen.dart（动态键） |
| `help.units.title` | 尺寸和单位 | Size and units | screens/help_screen.dart（动态键） |
| `help.viewer.body` | 在首页点“打开 STEP”，或者在“文件”、邮件、隔空投送等处选中 .step / .stp 文件，用分享菜单或“打开方式”选“STEP查看器”。正在转换时传来的文件，会在转换完成后打开。<br>单指旋转，双指缩放和移动；点一下零件可以选中，看它的尺寸，也可以只显示它或隐藏它。<br>转换得到的 STEP 可以从完成页或转换记录打开，和原 STL 的尺寸对比。相差超过最长边的 0.1%（至少 0.01 mm）时会提示。以前版本的记录没有保存 STL 尺寸，只能查看。<br>这里显示的是用于查看的近似网格，曲面零件的尺寸前会标“≈”。 | Tap Open STEP File on the home page. Or choose a .step or .stp file in Files, Mail, AirDrop or another app and pick STEP Viewer in the share menu or under Open With. A file that comes during a conversion opens when the conversion has finished.<br>Drag to turn, use two fingers to zoom and move. Tap a part to select it, see its size, show only this part or hide it.<br>A converted STEP file can be opened from the result page or the history and compared with the size of the STL. You are told when they differ by more than 0.1% of the longest side (0.01 mm at least). Records of earlier versions do not have the STL size and can only be viewed.<br>What you see is a mesh made for viewing. Sizes of curved parts are marked with ≈. | screens/help_screen.dart（动态键） |
| `help.viewer.title` | 查看 STEP 文件 | Viewing STEP files | screens/help_screen.dart（动态键） |
| `help.weld.body` | 有些软件导出 STL 时，本该是同一个点的顶点坐标差了极小的一点（例如球的极点），模型看起来是封闭的，实际上有肉眼看不见的缝，转出来就不是实体。<br>默认打开“合并重合顶点”：距离小于模型对角线百万分之一的顶点会被合成一个点，只处理缝隙边上的点，不会改动正常的薄壁和细小特征，也不会产生退化的三角形。完成页会提示“已自动修复”。<br>关掉后只合并坐标完全相同的点。 | Some programs export STL files where points that should be the same differ by a tiny amount (a sphere pole, for example). The model looks closed but has invisible gaps, so it does not become a solid.<br>Weld is on by default: vertices closer than one millionth of the model diagonal become one point. Only points on such gaps are touched; thin walls and small features are left alone and no degenerate triangles are created. The done screen then says the input was repaired.<br>Turn it off to join only identical coordinates. | screens/help_screen.dart（动态键） |
| `help.weld.title` | 合并重合顶点 | Weld near-coincident vertices | screens/help_screen.dart（动态键） |
| `pro.buy` | 解锁 Pro — {price} | Unlock Pro — {price} | screens/paywall_screen.dart |
| `pro.cancelled` | 已取消购买 | Purchase cancelled | screens/paywall_screen.dart |
| `pro.card.action` | 看看 Pro 包含什么 | See what’s included | widgets/pro_card.dart |
| `pro.card.batch.body` | 免费版一次转换一个文件。用 Pro 可以把这台设备能转换的文件一起转完。 | The free version converts one file at a time. With Pro, all files this device can convert run in one go. | screens/batch_screen.dart |
| `pro.card.body` | 还能导出 IGES，转换超过 {limit} 个面的大模型（视设备内存而定）。 | Plus IGES export and models over {limit} faces (depends on device memory). | screens/done_screen.dart, screens/home_screen.dart, screens/settings_screen.dart |
| `pro.card.close` | 关闭，不再显示 | Close and don’t show again | widgets/pro_card.dart |
| `pro.card.done.title` | 下次可以一次转换最多 {max} 个文件 | Next time, convert up to {max} files at once | screens/done_screen.dart |
| `pro.card.iges.body` | IGES 导出属于 Pro。这个模型导出为 STEP 是免费的。 | IGES export is part of Pro. Exporting this model to STEP is free. | screens/preview_screen.dart |
| `pro.card.iges.title` | 把这个模型导出为 IGES | Export this model as IGES | screens/preview_screen.dart |
| `pro.card.large.title` | 转换这样的大模型 | Convert large models like this one | screens/error_screen.dart, screens/preview_screen.dart |
| `pro.card.limit.body` | 用 Pro 转换，没有 {limit} 个面的限制。 | With Pro, the {limit}-face limit does not apply. | screens/error_screen.dart |
| `pro.card.near.body` | 它有 {faces} 个面，导出 STEP 免费。导出 IGES，或转换超过 {limit} 个面，需要 Pro。 | It has {faces} faces, so STEP export is free. IGES, and converting more than {limit} faces, need Pro. | screens/preview_screen.dart |
| `pro.card.near.title` | 这个模型快到免费上限了 | This model is close to the free limit | screens/preview_screen.dart |
| `pro.card.no_price` | 一次买断，不是订阅 | One-time purchase, not a subscription | widgets/pro_card.dart |
| `pro.card.price` | {price}，一次买断，不是订阅 | {price} · One-time purchase, not a subscription | widgets/pro_card.dart |
| `pro.card.title` | 一次转换最多 {max} 个文件 | Convert up to {max} files at once | screens/batch_screen.dart, screens/home_screen.dart, screens/settings_screen.dart |
| `pro.failed` | 购买未完成：{msg} | Purchase did not complete: {msg} | screens/paywall_screen.dart |
| `pro.feature.batch` | 一次转换多个文件 | Convert many files at once | screens/paywall_screen.dart（动态键） |
| `pro.feature.iges` | 导出 IGES，可用于 SolidWorks、UG 等 | IGES export for SolidWorks, UG and more | screens/paywall_screen.dart（动态键） |
| `pro.feature.large` | 超过 {limit} 个面的大模型（视设备内存而定） | Models over {limit} faces (depends on device memory) | screens/paywall_screen.dart（动态键） |
| `pro.free_note` | 免费：{limit} 个面以内的模型可导出 STEP。 | Free: STEP export for models up to {limit} faces. | screens/paywall_screen.dart |
| `pro.later` | 以后再说 | Not now | screens/paywall_screen.dart |
| `pro.not_active` | App Store 已处理购买，但 Pro 还没有生效。请稍后点“恢复购买”，无需再次付款。 | The App Store processed the purchase, but Pro is not active yet. Tap Restore Purchases later; there is no need to pay again. | screens/paywall_screen.dart |
| `pro.nothing_to_restore` | 没有找到可恢复的购买 | No purchases to restore | screens/paywall_screen.dart |
| `pro.pending` | 购买正在等待批准，批准后会自动解锁。 | Purchase pending approval. It will unlock automatically once approved. | screens/paywall_screen.dart |
| `pro.price_loading` | 正在加载价格… | Loading price… | screens/paywall_screen.dart |
| `pro.price_retry` | 重试 | Retry | screens/paywall_screen.dart |
| `pro.reason.batch` | 一次转换多个文件属于 Pro。 | Converting several files at once is part of Pro. | purchase/free_tier.dart（动态键） |
| `pro.reason.iges` | IGES 导出属于 Pro。 | IGES export is part of Pro. | purchase/free_tier.dart（动态键） |
| `pro.reason.triangles` | 这个模型有 {faces} 个面。免费版最多转换 {limit} 个面。 | This model has {faces} faces. Free conversion covers up to {limit}. | screens/preview_screen.dart, purchase/free_tier.dart（动态键） |
| `pro.reduce` | 减到 {percent}% 免费转换 | Reduce to {percent}% and convert free | screens/paywall_screen.dart |
| `pro.reduce.step` | 减到 {percent}% 并导出 STEP（免费） | Reduce to {percent}% and export STEP free | screens/paywall_screen.dart |
| `pro.restore` | 恢复购买 | Restore Purchases | screens/paywall_screen.dart |
| `pro.restored` | 已恢复购买 | Purchase restored | screens/paywall_screen.dart |
| `pro.status.free` | 免费版 | Free | screens/settings_screen.dart |
| `pro.status.pro` | Pro（已解锁） | Pro (unlocked) | screens/paywall_screen.dart, screens/settings_screen.dart |
| `pro.subtitle` | 一次购买，不是订阅。在本机转换，不会自动上传。 | One-time purchase. No subscription. Files are converted on your device and not uploaded automatically. | screens/paywall_screen.dart |
| `pro.success` | 已解锁 Pro，感谢支持！ | Pro unlocked. Thank you! | screens/paywall_screen.dart |
| `pro.title` | 解锁 IGES、批量转换和大文件 | Unlock IGES, batch and large files | screens/paywall_screen.dart |
| `pro.unavailable` | 暂时无法连接 App Store，转换功能不受影响。 | The App Store is not available right now. Conversion is not affected. | screens/paywall_screen.dart |
| `pro.unverified` | 购买暂时无法验证，请稍后重试，无需再次付款。 | The purchase could not be verified yet. Please try again later; there is no need to pay again. | screens/paywall_screen.dart |
| `pro.use_step` | 改用 STEP（免费） | Use STEP instead (free) | screens/paywall_screen.dart |
| `purchase.buying` | 正在购买… | Purchasing… | screens/paywall_screen.dart |
| `purchase.limit.daily` | 免费版每天可转换 {limit} 次，今天已用完。 | The free version allows {limit} conversions a day. Today’s are used up. | purchase/free_tier.dart（动态键） |
| `purchase.limit.meta` | 自定义文件信息属于完整版功能。 | Custom file info is a Pro feature. | purchase/free_tier.dart（动态键） |
| `purchase.mock_note` | 开发用模拟商店：不会扣费 | Development mock store: no charge | screens/paywall_screen.dart |
| `purchase.restoring` | 正在恢复… | Restoring… | screens/paywall_screen.dart |
| `settings.about.link_copied` | 无法打开浏览器，链接已复制： | Could not open the browser. The link was copied: | screens/licenses_screen.dart, screens/settings_screen.dart |
| `settings.about.privacy_policy` | 隐私政策 | Privacy Policy | screens/settings_screen.dart |
| `settings.about.support` | 支持与反馈 | Support & Feedback | screens/settings_screen.dart |
| `step.annotations` | 文件里还有尺寸或标注，这里不显示。 | The file also has dimensions or notes. They are not shown here. | step/step_screen.dart |
| `step.canvas` | {name} 的三维模型。零件可以在零件列表里选择。 | 3D model of {name}. Parts can be selected in the parts list. | step/step_screen.dart |
| `step.canvas.one` | {name} 的三维模型。 | 3D model of {name}. | step/step_screen.dart |
| `step.choose_other` | 选择其他文件 | Choose Another File | step/step_screen.dart |
| `step.closed_last_time` | 上次打开“{name}”时，App 意外关闭了。这个文件可能已损坏，或者对这台设备来说太大。 | The app closed unexpectedly while opening “{name}”. The file may be damaged or too large for this device. | screens/home_screen.dart |
| `step.compare.differs` | 与原 STL 相差 {d}（允许 {max}） | Differs from the STL by {d} ({max} allowed) | step/step_toolbar.dart |
| `step.compare.ok` | 与原 STL 尺寸一致 | Same size as the STL | step/step_toolbar.dart |
| `step.deselect` | 取消选择 | Clear selection | step/step_toolbar.dart |
| `step.edges` | 边线 | Edges | step/step_toolbar.dart |
| `step.error.empty.body` | 文件里没有实体或曲面，可能只有线条、点或文字。 | The file has no solids or surfaces. It may hold only lines, points or text. | step/step_screen.dart（动态键） |
| `step.error.empty.title` | 没有可显示的形状 | Nothing to show | step/step_screen.dart（动态键） |
| `step.error.external.body` | 这个文件只列出了零件，零件本身保存在另外的文件里。请让对方导出成包含全部零件的单个 STEP 文件。 | This file only lists its parts; they are stored in separate files. Ask for an export as one STEP file with everything in it. | step/step_screen.dart（动态键） |
| `step.error.external.title` | 零件在其他文件里 | The parts are in other files | step/step_screen.dart（动态键） |
| `step.error.format.body` | 它不是 STEP 文件，或者已经损坏。请让对方重新导出为 STEP。 | It is not a STEP file, or it is damaged. Ask for a new STEP export. | step/step_screen.dart（动态键） |
| `step.error.format.title` | 无法读取这个文件 | This file cannot be read | step/step_screen.dart（动态键） |
| `step.error.generic.body` | 读取时出现问题。请让对方重新导出，或换一个文件。 | Something went wrong while reading it. Ask for a new export, or choose another file. | step/step_screen.dart（动态键） |
| `step.error.generic.title` | 无法显示这个模型 | This model cannot be shown | step/step_screen.dart（动态键） |
| `step.error.io.body` | 文件可能已被移动或删除。请重新选择。 | It may have been moved or deleted. Choose it again. | step/step_screen.dart（动态键） |
| `step.error.io.title` | 打不开文件 | The file cannot be opened | step/step_screen.dart（动态键） |
| `step.error.memory.body` | 模型需要的内存超过了这台设备能提供的，所以停了下来。关闭其他 App 后可以再试。 | The model needs more memory than this device can give, so opening it was stopped. Close other apps and try again. | step/step_screen.dart（动态键） |
| `step.error.memory.title` | 内存不足 | Not enough memory | step/step_screen.dart（动态键） |
| `step.error.restart.body` | 上一个 STEP 文件还在读取，停不下来。请完全关闭 App 再打开，然后重试。 | The previous STEP file is still being read and cannot be stopped. Close the app completely, open it again and retry. | step/step_screen.dart（动态键） |
| `step.error.restart.title` | 请重新启动 App | Restart the app | step/step_screen.dart（动态键） |
| `step.error.too_large.body` | 这台设备无法流畅显示这么大的模型。 | This device cannot show a model of this size smoothly. | step/step_screen.dart（动态键） |
| `step.error.too_large.title` | 文件太大 | The file is too large | step/step_screen.dart（动态键） |
| `step.error.truncated.body` | 文件的结尾缺失，可能没有下载完。请重新下载，或让对方重新导出。 | The end of the file is missing. It may not have downloaded completely. Download it again, or ask for a new export. | step/step_screen.dart（动态键） |
| `step.error.truncated.title` | 文件不完整 | The file is incomplete | step/step_screen.dart（动态键） |
| `step.give_up` | 放弃 | Give Up | step/step_screen.dart |
| `step.hide` | 隐藏 | Hide | step/step_toolbar.dart |
| `step.hint.move` | 双指移动 | Two fingers to move | step/step_screen.dart |
| `step.hint.tap` | 点一下选零件 | Tap to pick a part | step/step_screen.dart |
| `step.hint.turn` | 单指转动 | Drag to turn | step/step_screen.dart |
| `step.hint.zoom` | 捏合缩放 | Pinch to zoom | step/step_screen.dart |
| `step.incoming.failed` | 文件没有传过来。请重试，或在 App 里选择它。 | The file did not arrive. Try again, or choose it in the app. | step/incoming_files.dart |
| `step.incoming.wait` | “{name}”会在当前任务完成后打开 | “{name}” opens when this has finished | step/incoming_files.dart |
| `step.info` | 文件信息 | File info | step/step_screen.dart |
| `step.info.approx` | 带 ≈ 的尺寸按显示用的三角形计算，曲面处会有很小的误差。 | Sizes marked ≈ are measured on the triangles used for display, so curved shapes can be off by a little. | step/step_screen.dart |
| `step.info.schema` | STEP 版本 | STEP version | step/step_screen.dart |
| `step.info.triangles` | 三角形 | Triangles | step/step_screen.dart |
| `step.info.unit` | 文件单位 | Unit in the file | step/step_screen.dart |
| `step.info.unit.cm` | 厘米 | Centimetres | step/step_screen.dart（动态键） |
| `step.info.unit.ft` | 英尺 | Feet | step/step_screen.dart（动态键） |
| `step.info.unit.in` | 英寸 | Inches | step/step_screen.dart（动态键） |
| `step.info.unit.m` | 米 | Metres | step/step_screen.dart（动态键） |
| `step.info.unit.mm` | 毫米 | Millimetres | step/step_screen.dart（动态键） |
| `step.info.unit.um` | 微米 | Micrometres | step/step_screen.dart（动态键） |
| `step.info.unit_none` | 没有写 | Not given | step/step_screen.dart |
| `step.keep_waiting` | 继续等 | Keep Waiting | step/step_screen.dart |
| `step.low_detail` | 正以较低精度显示，曲面会粗糙一些，尺寸也不够准。 | Shown with less detail. Curves look coarser and sizes are less exact. | step/step_screen.dart |
| `step.missing` | 文件没有完整显示。缺少：{list}。 | Not everything in this file is shown. Missing: {list}. | step/step_screen.dart |
| `step.missing.colors` | 部分颜色 | some colors | step/step_screen.dart |
| `step.missing.external` | 存放在另外 {n} 个文件里的零件 | parts stored in other files (files: {n}) | step/step_screen.dart |
| `step.missing.faces` | 损坏的面 {n} 个 | damaged faces ({n}) | step/step_screen.dart |
| `step.missing.parts` | 零件 {n} 个 | parts ({n}) | step/step_screen.dart |
| `step.missing.sep` | 、 | ,  | step/step_screen.dart |
| `step.only_this` | 只看这个 | Show Only This | step/step_toolbar.dart |
| `step.open` | 打开 STEP | Open STEP File | screens/home_screen.dart |
| `step.open_hint` | 查看 .step 和 .stp 模型 | View .step and .stp models | screens/home_screen.dart |
| `step.part.failed` | 无法显示 | Cannot be shown | step/step_parts_panel.dart |
| `step.part.hide` | 隐藏 {name} | Hide {name} | step/step_parts_panel.dart |
| `step.part.pending` | 准备中… | Preparing… | step/step_parts_panel.dart |
| `step.part.show` | 显示 {name} | Show {name} | step/step_parts_panel.dart |
| `step.part_n` | 零件 {n} | Part {n} | step/step_parts_panel.dart |
| `step.parts` | 零件 | Parts | step/step_parts_panel.dart, step/step_screen.dart, step/step_toolbar.dart |
| `step.reset` | 复位 | Reset | step/step_toolbar.dart |
| `step.retry_low` | 降低精度重试 | Try With Less Detail | step/step_screen.dart |
| `step.show_all` | 全部显示 | Show All | step/step_toolbar.dart |
| `step.shown` | 已显示 {x} / 共 {y} 个零件 | {x} of {y} parts shown | step/step_screen.dart |
| `step.size.model` | 整体尺寸 | Overall size | step/step_screen.dart, step/step_toolbar.dart |
| `step.size.part` | 零件尺寸 | Part size | step/step_toolbar.dart |
| `step.size.read` | X {x}，Y {y}，Z {z}，单位{unit} | X {x}, Y {y}, Z {z} {unit} | step/step_toolbar.dart |
| `step.stage.checking` | 正在检查文件… | Checking the file… | step/step_screen.dart（动态键） |
| `step.stage.converting` | 正在整理零件… | Arranging the parts… | step/step_screen.dart（动态键） |
| `step.stage.meshing` | 正在准备画面… | Preparing the view… | step/step_screen.dart |
| `step.stage.reading` | 正在读取文件… | Reading the file… | step/step_screen.dart（动态键） |
| `step.stage.waiting` | 正在等上一个任务结束… | Waiting for the previous task to finish… | step/step_screen.dart（动态键） |
| `step.stalled` | 已经有一会儿没有进展了。文件可能很复杂，也可能已损坏。 | No progress for a while. The file may be very complex, or damaged. | step/step_screen.dart |
| `step.unit.in` | 英寸 | inches | step/step_toolbar.dart |
| `step.unit.mm` | 毫米 | millimetres | step/step_toolbar.dart |
| `step.unit.switch` | 长度单位 | Length unit | step/step_toolbar.dart |
| `step.unit.unknown` | 文件没有写单位，这里按毫米显示。 | The file does not say its unit. Sizes assume millimetres. | step/step_screen.dart |
| `step.view.back` | 后 | Back | step/step_toolbar.dart（动态键） |
| `step.view.bottom` | 下 | Bottom | step/step_toolbar.dart（动态键） |
| `step.view.corner` | 立体 | Corner | step/step_toolbar.dart（动态键） |
| `step.view.front` | 前 | Front | step/step_toolbar.dart（动态键） |
| `step.view.left` | 左 | Left | step/step_toolbar.dart（动态键） |
| `step.view.right` | 右 | Right | step/step_toolbar.dart（动态键） |
| `step.view.top` | 上 | Top | step/step_toolbar.dart（动态键） |
| `step.view_named` | 查看 {name} | View {name} | screens/batch_screen.dart, screens/home_screen.dart |
| `step.view_result` | 查看模型并对比尺寸 | View Model and Compare Sizes | screens/done_screen.dart |
| `step.views` | 视图 | Views | step/step_toolbar.dart |
| `step.visible` | 正在显示 {x} / {y} 个零件 | Showing {x} of {y} parts | step/step_toolbar.dart |
| `step.wrong_type` | 请选择 .step 或 .stp 文件 | Choose a .step or .stp file | step/incoming_files.dart, step/step_screen.dart |
| `support.body` | 如果“STEP查看器”对你有帮助，可以自愿支持开发。每次支持都是一次性购买，可再次支持，不会自动续费；它不会解锁任何功能，也不会改变转换额度。免费版可把单个文件转换为 STEP；IGES、批量转换和超过免费面数上限的大模型需要 Pro（一次性买断，与支持是两件事）。 | If STEP Viewer helps you, you may support its development. Each tip is a one-time purchase and may be repeated. It does not renew automatically, unlock features, or change conversion limits. The free version converts single files to STEP; IGES, batch conversion and models over the free face limit need Pro, a separate one-time purchase. | screens/support_screen.dart |
| `support.button` | 支持 {price} | Tip {price} | screens/support_screen.dart |
| `support.cancelled` | 已取消 | Cancelled | screens/support_screen.dart |
| `support.failed` | 支持未完成：{msg} | The tip did not complete: {msg} | screens/support_screen.dart |
| `support.loading` | 正在加载… | Loading… | screens/support_screen.dart |
| `support.pending` | 购买等待批准或处理，确认后会自动更新。你可以继续使用转换功能。 | Purchase pending approval or processing. It will update automatically. You can keep converting. | screens/support_screen.dart |
| `support.retry` | 重试 | Retry | screens/support_screen.dart |
| `support.thanks` | 感谢支持！转换功能和额度保持不变。 | Thank you for your support! Features and limits are unchanged. | screens/support_screen.dart |
| `support.title` | 支持开发 | Support Development | screens/settings_screen.dart, screens/support_screen.dart |
| `support.unavailable` | 暂时无法加载支持选项，转换功能不受影响。 | Support options are unavailable right now. Conversion is not affected. | screens/support_screen.dart |
| `support.unverified` | 交易暂未验证，请稍后重试，无需再次付款。 | The transaction could not be verified yet. Please try again later; there is no need to pay again. | screens/support_screen.dart |
| `x.background.expired` | App 在后台停留太久，系统收回了后台时间，转换已停止。请回到 App 后重试。 | The app stayed in the background too long and the system ended its background time, so the conversion stopped. Try again with the app open. | screens/converting_screen.dart |
| `x.clear_confirm` | 确定清空所有转换记录吗？ | Clear all conversion history? | screens/history_screen.dart |
| `x.converting.background` | 可以切到其他 App，转换会在后台继续一小段时间 | You can switch apps; the conversion keeps running for a short while | screens/converting_screen.dart |
| `x.copied` | 已复制 | Copied | screens/error_screen.dart, step/step_test_info.dart |
| `x.core_unavailable.body` | 正式版需要本机的 stl2stp-core 才能转换文件。这次没有加载成功，不能继续。请重新安装 App。如果仍然失败，请联系支持。 | This release needs the on-device stl2stp-core to convert files. It failed to load, so the app cannot continue. Reinstall the app. If it still fails, contact support. | screens/core_load_error_screen.dart |
| `x.core_unavailable.title` | 转换引擎不可用 | Conversion engine unavailable | screens/core_load_error_screen.dart |
| `x.demo_banner` | 演示模式：未找到 stl2stp-core 转换引擎，转换结果只是占位文件。 | Demo mode: stl2stp-core was not found, outputs are placeholders. | screens/home_screen.dart |
| `x.drop_here` | 松开即可导入 | Release to import | widgets/stl_drop.dart |
| `x.drop_not_stl` | 只支持 .stl 文件 | Only .stl files are supported | widgets/stl_drop.dart |
| `x.engine` | 转换引擎 | Engine | screens/settings_screen.dart |
| `x.history.missing_file` | “{name}”已不存在，无法分享。可以把这条记录删掉。 | “{name}” no longer exists and cannot be shared. You can remove this record. | widgets/history_list.dart |
| `x.history.remove` | 删除记录 | Remove | widgets/history_list.dart |
| `x.history.share` | 分享 | Share | widgets/history_list.dart |
| `x.history.swipe_hint` | 向右滑动再次分享，向左滑动删除 | Swipe right to share again, left to delete | screens/history_screen.dart, screens/home_screen.dart |
| `x.language.en` | English | English | screens/settings_screen.dart |
| `x.language.zh` | 中文 | 中文 | screens/settings_screen.dart |
| `x.licenses.all` | 全部开源组件许可 | All open-source licenses | screens/licenses_screen.dart |
| `x.licenses.app_source` | 本 App 源代码和构建脚本 | App source code and build scripts | screens/licenses_screen.dart |
| `x.licenses.app_text` | 查看 Apache 2.0 许可全文 | Read the Apache 2.0 license | screens/licenses_screen.dart |
| `x.licenses.occt_source` | OCCT 8.0.1 源代码 | OCCT 8.0.1 source code | screens/licenses_screen.dart |
| `x.licenses.occt_text` | 查看 OCCT 许可全文 | Read the OCCT license | screens/licenses_screen.dart |
| `x.licenses.others` | Flutter 框架和引擎组件、Dart 包、图标字体、OCCT 源代码里自带的第三方代码各自的许可证，以及上面两份许可全文，都在这里。 | The licenses of the Flutter framework and engine components, the Dart packages, the icon font and the third-party code inside the OCCT source, plus the two license texts above. | screens/licenses_screen.dart |
| `x.licenses.rebuild` | 本 App 的源代码和构建脚本是公开的。iOS 构建脚本 mobile/app/tool/ios/build_ios_core.sh 会下载 OCCT 8.0.1 源代码并编译。你可以换成自己修改过的 OCCT 源代码，再重新构建 App。需要装有 Xcode 的 Mac、CMake、Ninja、Python 3 和 Flutter；装到设备上要用你自己的 Apple 签名。 | The source code and build scripts of this app are public. The iOS build script, mobile/app/tool/ios/build_ios_core.sh, downloads the OCCT 8.0.1 source and compiles it. You can substitute your own modified OCCT source and rebuild the app. This needs a Mac with Xcode, CMake, Ninja, Python 3 and Flutter, and your own Apple signing to install it on a device. | screens/licenses_screen.dart |
| `x.memory.continue` | 仍然转换 | Convert anyway | screens/memory_dialog.dart |
| `x.memory.pressure` | 系统提示内存紧张，转换已安全停止，没有生成文件。减少面数后再试。 | The system ran low on memory, so the conversion was stopped safely. No file was written. Reduce faces and try again. | screens/converting_screen.dart |
| `x.memory.refuse.body` | 预计需要约 {need}，超过本机可用的约 {budget}。请先把面数减到 {percent}% 左右再转换。 | About {need} is needed, more than the {budget} available. Reduce faces to about {percent} % first. | screens/memory_dialog.dart |
| `x.memory.refuse.title` | 内存不够 | Not enough memory | screens/memory_dialog.dart |
| `x.memory.simplify` | 减到 {percent}% 再转换 | Reduce to {percent} % | screens/memory_dialog.dart |
| `x.memory.warn.body` | 预计需要约 {need}，本机可用约 {budget}。转换可能变慢，或被系统中止。建议先减少面数。 | About {need} is needed and about {budget} is available. The conversion may be slow or stopped by the system. Reducing faces is recommended. | screens/memory_dialog.dart |
| `x.memory.warn.title` | 这个模型可能占用很多内存 | This model may need a lot of memory | screens/memory_dialog.dart |
| `x.not_solid` | 模型不封闭，已按曲面导出（没有实体） | The model is open, exported as surfaces (no solid) | screens/done_screen.dart |
| `x.open_path.hint` | /path/to/model.stl | /path/to/model.stl | screens/flow.dart |
| `x.open_path.picker_failed` | 系统文件选择器不可用，请直接输入路径。 | The system file picker is unavailable. Type a path instead. | screens/flow.dart, step/step_screen.dart |
| `x.open_path.title` | 输入 STL 文件路径 | Enter STL file path | screens/flow.dart |
| `x.pro_name` | Pro | Pro | widgets/pro_card.dart |
| `x.repaired` | 输入模型有瑕疵，已自动修复 | The input had defects and was repaired | screens/done_screen.dart |
| `x.reset_purchase` | 重置购买状态（开发用） | Reset purchase (dev only) | screens/settings_screen.dart |
| `x.sample` | 用示例模型试试 | Try a sample model | screens/home_screen.dart |
| `x.save_failed` | 没有保存成功，请重试，或点“分享…”。 | The file was not saved. Try again, or use Share…. | screens/flow.dart |
| `x.saved_to` | 已保存：{name} | Saved: {name} | screens/flow.dart |
| `x.share_failed` | 无法打开分享面板，请重试。 | Could not open the share sheet. Try again. | screens/batch_screen.dart, screens/flow.dart |
| `x.share_unavailable` | 此平台不支持系统分享，文件路径已复制到剪贴板。 | Sharing is not supported here. The file path was copied. | screens/flow.dart |
| `x.split.placeholder` | 在左侧打开 STEP 或导入 STL，也可以从转换记录分享 | Open a STEP file or import an STL on the left, or share from the history | screens/home_screen.dart |
| `x.verify_failed` | 校验未通过，建议换“更严格”方式再转一次 | Verification failed. Try the Stricter preset. | screens/done_screen.dart |
| `x.weld` | 合并重合顶点 | Weld near-coincident vertices | screens/preview_screen.dart |
| `x.weld.desc` | 把几乎重合（小于模型尺寸百万分之一）的顶点当成同一个点，修补导出软件留下的微小缝隙。关掉后只合并坐标完全相同的点。 | Treats vertices closer than one millionth of the model size as one point, closing microscopic gaps left by exporters. When off, only identical coordinates are joined. | screens/preview_screen.dart |

