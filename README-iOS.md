# 活宝 iOS（未签名）

SwiftUI 重写核心功能，Bundle ID `com.huobao.football`，显示名「活宝」，图标为现有胖足球 Logo，iOS 16+，仅竖屏。

## 已实现
- 首页四玩法入口：任九 / 胜负彩 / 竞彩 / 北单机选
- 任九/胜负彩：新浪对阵同步、双选/三选步进、点场次号定胆、注数金额联动、保存方案
- 竞彩/北单：捷报在售场次同步、玩法选择（胜平负/让球/比分/进球数/半全场）、场数/倍数、串关注数计算、保存方案
- 手动选单（同步安卓 v1.52）：四玩法机选/手动切换；竞彩混合过关/胜平负/让球/比分/进球数/半全场、北单胜平负/比分/进球数/半全场/上下单双标签，每场卡片选项带赔率复式多选、每场只选一种玩法、混合展开比分三区；底部深蓝栏已选场数/注数金额/理论最高奖金/查看明细/过关多选/倍数/清空/确定，官方规则拦截（各玩法关数上限、总场次、单票6000、竞彩单关标注、北单单玩法）；任九/胜负彩逐场点3/1/0可双选三选、任九选满9场拦截。保存标注手动，格式与机选一致。版本 1.52(53)
- 查看结果：四玩法切换拉赛果（比分+310彩果）、我的方案命中核对、清空只清当前玩法
- 我的方案：分类筛选、删除进回收站、回收站恢复/彻底删除/清空
- 扫票：相册选图 + Vision 中文 OCR，粗解析玩法/期号/注数金额，原文随方案保存
- 分享图：ImageRenderer 绘制分享卡（带选号/赔率位），系统分享
- 检查更新：请求主机 version.json 比对版本（IPA 更新仍需自签或 TestFlight）

## 未实现 / 与安卓版差距
- 扫票逐场选号解析远不如安卓版（安卓经多轮实票修复）；iOS 版只粗解析+存原文，保存前需人工核对
- 开奖弹窗五列彩果带赔率、历史期下拉、奖金精算、过期归档未移植
- 机选条件弹窗、机选后手动编辑选号、票据报号图未移植

## 构建未签名 IPA（需 Mac + Xcode）
本工程在 Linux 环境编写，无 iOS SDK，未能在此编译出可运行的 Mach-O，因此没有现成 IPA。
在 Mac 上：
1. 打开 `Huobao.xcodeproj`，确认 Signing 关闭（工程已设 CODE_SIGNING_ALLOWED=NO）
2. 或命令行运行 `./build-unsigned-ipa.sh`，生成 `huobao-unsigned.ipa`（Payload/Huobao.app）
3. 未签名 IPA 不能直接安装：需用个人开发者账号自签（只能装注册设备）、企业签，或上传 TestFlight 分发

## GitHub Actions 免费 Mac CI 构建（无需本地 Mac）
工程已带共享 scheme（Huobao.xcodeproj/xcshareddata/xcschemes/Huobao.xcscheme）和
.github/workflows/build-unsigned-ipa.yml（macos-15 runner，xcodebuild 未签名构建）。
用法：把本目录推到 GitHub 仓库根目录（公开仓库 Actions 免费；私有仓库有免费额度），
在 Actions 页手动运行 "Build unsigned IPA"，完成后下载 artifact huobao-unsigned-ipa。
注意：CI 产物仍是未签名 IPA，不能直接安装，需自签/企业签/TestFlight。

## 本地已做的验证（Linux，2026-12-31）
- Swift 6.0.3 Linux 工具链 swiftc -parse：6 个 Swift 文件语法解析全部通过
- 抽取 combo/passNotes/正则 groups 编译运行：8 项逻辑断言全部通过
- Info.plist、Assets JSON、AppIcon 尺寸、scheme XML、workflow YAML 静态检查通过
- 未验证：SwiftUI/Vision/PhotosUI 类型检查与真机构建（Linux 无 iOS SDK），需 Mac CI 或本地 Xcode

## 同步安卓更新 (2026-12-31)
- App 名改「活宝」, 全工程活宝足彩->活宝(显示名/标题/分享图)。
- 多选过关: 单场/2关..最高关任意多选勾选, 存自由过关 N场-a,b关, 注数组合数求和(5场2,3,4,5关=26注); 总场次上限竞彩10/北单15与单注最高关数分开(竞彩比分半全场4/进球6/胜平负让球8, 北单比分3/进球半全场上下单双6/胜平负15); 玩法选项竞彩加混合、北单加上下单双。
- 勾选固定场次: 竞彩/北单列表勾选框, 勾了只在勾选场次随机, 场数上限随勾选数收紧。
- 中奖徽章: 全部核对完全中显中奖(winBadgeText奖金可算显金额, iOS暂无票面赔率精算金额以官方为准)。
- 验证: swiftc -parse 6文件全过, 纯逻辑断言PASS; 未经Xcode真机构建。
