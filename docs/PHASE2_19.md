# Phase 2.19 P1 真人掌上壓自然遮擋

**初步驗收，未達正式樣本要求。** 四條新片，按畫面辨認共 11 人，32 次不同事件。清楚重現 8 人 25 次，距 10 人 30 次差 2 人 5 次。另 3 人 7 次只屬部分或模糊重現。另剔除 Q1 兩段，手錶仍可見，未確認完全遮擋。無模擬、無改程式或調參。只測 Mac 離線重播，無 iPhone 或即時效能結論。

## 結果

每格按事件計。錯選指有唯一匹配目標但選了其他偵測，可能包括重複框。失鎖指曾鎖定後在計分窗內失去或轉換鎖 ID。未鎖指至首次重現仍未取得鎖。難辨指至少一幀未能唯一匹配軀幹。各項可重疊，計至首次成功或觀察窗完結。誤差為首次重現時，已鎖且選對、原始腕點置信度足夠嘅樣本中位數，以軀幹長度為單位。括號內為有效數，缺測仍保留在恢復分母。

組別 | 模式 | 恢復 | 未恢復 | 錯選 | 失鎖 | 未鎖 | 難辨 | 腕誤差 | 成功耗時
---|---|---|---|---|---|---|---|---|---
清楚 | 自動 | 2/25（8%） | 23 | 10 | 0 | 0 | 18 | 0.144（5） | 兩次均 0 ms
清楚 | 直接點選 | 3/25（12%） | 22 | 0 | 0 | 13 | 17 | 0.116（8） | 三次均 0 ms
清楚 | 預覽後點選 | 3/25（12%） | 22 | 0 | 0 | 13 | 17 | 0.116（8） | 三次均 0 ms
部分或模糊 | 自動 | 0/7 | 7 | 2 | 0 | 0 | 5 | 無（0） | 無
部分或模糊 | 直接點選 | 1/7（14.29%） | 6 | 0 | 0 | 0 | 5 | 0.334（2） | 0 ms
部分或模糊 | 預覽後點選 | 1/7（14.29%） | 6 | 0 | 0 | 0 | 5 | 0.334（2） | 0 ms

0 ms 代表首次可見幀即合格。其後 33、67、100 ms 均無新增成功。超窗未觀察，不能推斷永不恢復。耗時按畫面時間計，不代表模型推理時間。自動無指定目標，同一鏡頭多個候選共用相同自動選人行為。錯選包含起初已選其他人，不能解讀成中途轉人次數。重複參加者、同步動作及同場事件有關連。難辨率高，無法單憑結果歸因於追蹤器。無遮擋期間腕點真值，不推論隱藏位置精度，亦不可同舊片模擬比率合併。

### 個案

下表列出所有獲評事件嘅首次可見幀。每列餘下事件均未恢復。兩種點選結果逐項一致。

目標 | 組別 | 所有重現幀 | 自動成功 | 兩種點選各自成功
---|---|---|---|---
A | 清楚 | 49、79、133、165 | — | —
R | 清楚 | 89 | 89 | 89
N1 | 清楚 | 87、134 | — | —
N2 | 清楚 | 76、135 | — | —
Q2 | 清楚 | 87、120、147、173 | — | —
XB1 | 清楚 | 84 | 84 | —
B1 | 清楚 | 17、41、67、92 | — | —
B2 | 清楚 | 68、94、119 | — | 119
I | 清楚 | 36、60、83、107 | — | 60
N3 | 部分或模糊 | 73、138 | — | —
B3 | 部分或模糊 | 121 | — | 121
XB5 | 部分或模糊 | 58 | — | —
B5 | 部分或模糊 | 17、42、67 | — | —

## 凍結及判準

使用 `48280c56ad88278df4a7b6031716433140c0cba6`、原 People 及 RTMPose-X。推理前核對執行檔與權重，凍結本機 labels、protocol 及七段影片。以原片起點加零起算幀號除 30 得秒數。逐格檢視遮擋邊界，標記遮擋開始、首次重現、目標點選、近側肩髖及遠側手腕。XB1、XB5 分別與 B1、B5 同人，屬較早週期。I 位於黑衣參加者後方。N1 至 N3 按畫面左至右。人數按服飾、相對位置及連續畫面推定，無跨鏡身份證明。

A、R、Q2 評右腕，其餘評左腕。按身體朝向、手臂連接、手錶、AFN 字樣及計時器判側。無程式翻轉或按輸出換側。尤其 A、I、X、B 缺乏獨立鏡像證明。正面以偏斜高角度為主，缺少水平正面。單人手標有邊界及像素誤差，P 組無法精確判斷腕心。短窗以固定肩髖作近似，重現至第 3 幀按兩端手標線性插值，快速移動及鏡頭平移可影響結果。

沿用 [2.18](PHASE2_18.md) 自然片身份及量度門檻。今次固定最後兩個遮擋幀及重現起計四幀。每幀近側肩、髖置信度均 ≥0.30，距各自標記均 ≤0.50 軀幹長度，必須唯一匹配。由最後兩個遮擋幀至成功幀須一直選中目標並維持同一非空鎖。成功幀須無換側、顯示為 smoothed、原腕置信度 ≥0.30、原腕誤差 ≤0.10。自動從片頭追蹤，R 避開切鏡。直接點選由點選幀開始，預覽先追蹤再點選。每次只發一次手勢，無命中不退回自動。

## 來源及篩選

DVIDS 搜尋 hand release push ups、push-up challenge、memorial pushups。逐頁查 PUBLIC DOMAIN 標記，遵守 [DVIDS 使用限制](https://www.dvidshub.net/about/copyright)。只作本機分析，無發佈畫面。27 個來源中 24 條完整下載，以下連結指向來源頁，雜湊為原檔 SHA-256。按來源編號、檔案雜湊、人物服飾、場景與鏡頭排重。排除既有開發集、Commons、Penn 及上輪 DVIDS 片。首輪以開頭最多 64 秒每秒一格篩查，再抽查候選區間。剔除理由只適用於已檢視片段。

來源 | 署名（經 DVIDS） | 篩選 | SHA-256
---|---|---|---
[1031653](https://www.dvidshub.net/video/1031653/get-fit-hand-release-push-ups-no-graphics) | Video by Airman 1st Class Ryan Bratton, AFN Spangdahlem | a 32–38 秒，斜側，放手再撐地 | `02fef6c1e23b84195ca85a0c112929d7d545ba5fc113babb879381536642afbe`
[692522](https://www.dvidshub.net/video/692522/plyo-push-ups-hands-out) | Video by Capt. Matthew Holfinger, U.S. Marine Corps Training and Education Command | 遠景或腕部太細，無明確完整週期 | `f27e0b555b4f77f89d317f66b23912f2b7070c07745dfe5551ded5607a9a9c9b`
[964035](https://www.dvidshub.net/video/964035/oregon-national-guard-physician-assistant-sets-new-world-record-hand-release-push-ups) | Video by Maj. Wayne Clyne, Oregon National Guard Public Affairs Office | r 32–36 秒，側面，避開開頭切鏡，從幀 18 開始追蹤 | `467b80ac468b2aca69d66858fb243cb3356df1677fc93d86db7dec463f40498f`
[753715](https://www.dvidshub.net/video/753715/buddy-side-mount-push-up) | Video by Capt. Matthew Holfinger, U.S. Marine Corps Training and Education Command | 雙人交疊，難以核對手腕或軀幹 | `59e0e1a9f8e59ce87d43d04d235084b75c099e0961596ee4744aec4251af0769`
[771265](https://www.dvidshub.net/video/771265/physical-therapy-conquer-your-push-ups) | Video by Airman 1st Class Melody Bordeaux, 59th Medical Wing | 38–42 秒遠腕持續可見 | `e73f390ceee3a4ee7718a0a5b3fc00564247b78a4529facffa5796674b14b245`
[703028](https://www.dvidshub.net/video/703028/pushups) | Video by Pierre Nelson, Pentagon Force Protection Agency | 121–126 秒切鏡，手腕不清 | `227a0d15469c62ea242331e48607788c31d091eabd091a16c62b3b06ccd6bddd`
[725446](https://www.dvidshub.net/video/725446/acft-series-3-hand-release-push-up) | Video by Sgt. Jeremiah Meaney, 525th Expeditionary Military Intelligence Brigade | 73–79 秒淡出，無完整重現 | `cab05fc78200aa6bd4f71e1f80defcae2230605283666b203f2a4ada4a77e7a7`
[679633](https://www.dvidshub.net/video/679633/clap-pushups) | Video by Capt. Matthew Holfinger, U.S. Marine Corps Training and Education Command | 分屏、重複動作或畫面太細 | `5fe65a0b870a6ddf50d5da66764dd31543ddb91a97eb025f56f99c739171c322`
[807856](https://www.dvidshub.net/video/807856/air-force-mountaineers-do-20-pushups-20310-feet) | Video by Matthew Hilborn, War.gov | 3–5 秒手髖出框 | `a0963601e0164842c332198e4c4572ac5d8c12f320d2c0875c679c0a2f6d5a30`
[921177](https://www.dvidshub.net/video/921177/b-roll-tacp-24-hour-run-challenge-memorial-pushups) | Video by Pfc. Alexcia Rupert and Spc. Ashley Xie, 22nd Mobile Public Affairs Detachment | i 0–5、x 4–7、b 7–12 秒，側面多人平移。i 只取 4 秒前事件 | `5304e1654aab7070489ee6ad3fa1b93917fec644d4de8ad66695a93310e269d6`
[638236](https://www.dvidshub.net/video/638236/pushups) | Video by Capt. Matthew Holfinger, U.S. Marine Corps Training and Education Command | 分屏、重複動作或畫面太細 | `a7ea67710ffc300115c22f2c9443c35c317738bb31aa1420ed78c89061e58509`
[636850](https://www.dvidshub.net/video/636850/clap-chest-pushups) | Video by Capt. Matthew Holfinger, U.S. Marine Corps Training and Education Command | 分屏、重複動作或畫面太細 | `19fabd719505e6a7eb6663aa4f39365d5fbcab2c7c4df331751363bb04e854c7`
[636810](https://www.dvidshub.net/video/636810/alternating-plyo-pushups) | Video by Capt. Matthew Holfinger, U.S. Marine Corps Training and Education Command | 分屏、重複動作或畫面太細 | `cfe80643a254cfdb4a7ca29515ada2c9ae1ec1c4ec41f683ef835f72d34241fc`
[706597](https://www.dvidshub.net/video/706597/team-kodiak-save-22-push-up-challenge) | Video by Petty Officer 1st Class Ali Blackburn, U.S. Coast Guard Arctic | 12–22 秒遠景人群或切鏡 | `cb576ec0489e1458146ea063d8032e8f936d939c906a065af712e5309e2d7cb2`
[630440](https://www.dvidshub.net/video/630440/coast-guard-base-kodiak-and-tenant-commands-participate-save-22-push-up-challenge) | Video by Petty Officer 1st Class Charly Tautfest, U.S. Coast Guard Arctic | 77–82 秒上撐仍遮擋 | `9c71f703cbf0201556cb9765924e7575bd27ad6a5049b71e99b58b659bcbf313`
[857919](https://www.dvidshub.net/video/857919/camp-humphreys-participates-suicide-prevention-awareness-push-up-challenge-b-roll) | Video by Senior Airman Ireland Summers, AFN Humphreys | n 2–7、q 42–48 秒，正面偏斜高角度、多人 | `7ac351fb3249e1584907937cfb474eb5c8331b0966a4c8646104dc7402ad2d02`
[747920](https://www.dvidshub.net/video/747920/see-10-do-10-push-up-challenge) | Video by Julie Frederick and Jonathan Stinson, U.S. Army Garrison - Redstone Arsenal | 遠景或腕部太細，無明確完整週期 | `4b0a8971d1c584518abd4ad77f5b54060fb5bd2edab880c36c0544d1fb73c31b`
[1002760](https://www.dvidshub.net/video/1002760/friendship-day-26-promo-video-push-up-challenge) | Video by Cpl. Colin Thibault, Marine Corps Air Station Iwakuni | 分屏、重複動作或畫面太細 | `45fb52d66c6c62e9f0566eb8635a5e3aa29d986865f0b04ff7170eec9bdfb3d9`
[551405](https://www.dvidshub.net/video/551405/knee-elbow-push-up) | Video by Capt. Matthew Holfinger, U.S. Marine Corps Training and Education Command | 5–7 秒保持姿勢 | `35092f5f0d2a4b72ecfbb8a34269e07f3ae77be8417f2102f63605a2641af55d`
[283728](https://www.dvidshub.net/video/283728/push-up-demonstration) | Video by Petty Officer 2nd Class Andrea Perez, Navy Personnel Command | 54–68 秒只見手指 | `6b880af97842a8f29310784d64f0920fb8865a30e93ad7f1ccf0a29fa1bbe55e`
[695717](https://www.dvidshub.net/video/695717/depth-push-up) | Video by Capt. Matthew Holfinger, U.S. Marine Corps Training and Education Command | 遠景或腕部太細，無明確完整週期 | `8f19a275c810c982fcf9c41b72f0eb0689b2ac3caf1460645760483e7a4e8397`
[590723](https://www.dvidshub.net/video/590723/follow-me-fitness-normal-base-push-up) | Video by Cpl. David Delgadillo, 2nd Marine Division | 20–34 秒正面腕部持續可見 | `9bef8ee2ad96ce1004a03057896978c7d6e332883f8fa6f5825926819983d74a`
[692881](https://www.dvidshub.net/video/692881/traveling-push-up) | Video by Capt. Matthew Holfinger, U.S. Marine Corps Training and Education Command | 遠景或腕部太細，無明確完整週期 | `856db229269409edad515dbca4b28951d98c9fe4d0356d85dd9cf777c4b32cc6`
[753245](https://www.dvidshub.net/video/753245/buddy-stacked-push-up) | Video by Capt. Matthew Holfinger, U.S. Marine Corps Training and Education Command | 雙人交疊，難以核對手腕或軀幹 | `9ac7a8ffdea5ad6f73639841f9270a572f8b382e61bc95d359beddb2ef4f5005`
[911088](https://www.dvidshub.net/video/911088/us-marines-participate-acft) | 見來源頁 | 下載未完成，未重試，排除 | —
[792856](https://www.dvidshub.net/video/792856/army-combat-fitness-test-walter-reed-army-institute-research) | 見來源頁 | 下載未完成，未重試，排除 | —
[893054](https://www.dvidshub.net/video/893054/future-soldier-preparatory-course-pt-hand-release-push-up-arm-extension-hrp) | 見來源頁 | 下載未完成，未重試，排除 | —

## 本機重現

影片、標註、SwiftPM 包裝、原始偵測及 CSV 只存於 `research/cache/219`。乾淨 checkout 缺少私人快取，不能獨立還原人工標註。labels 的六欄為目標、片段、近側、點選幀及 x/y。十一欄為遮擋首幀、首次可見幀、分類、肩髖及首末腕點各 x/y。原點左上。C 清楚，P 部分或模糊，U 剔除。labels SHA-256 為 `2347e85abe2b0fc31e94b08969a697c926d7e2cf308caae33731e233cbc4b67b`，protocol 為 `4acf38cac2a3f492f495372301dead694365bd21db06012724c56433f8c43ae3`。

從 repo 根目錄執行。freeze 記錄原模型路徑及權重、model.mil、CLI 雜湊。正常使用現有 poses。只在缺失時按來源表用 cut.sh 擷取相同區間並重建偵測。SwiftPM 包裝依賴根目錄 SkeletonMotionTracker 及 TrackerEval 的 Fixture.swift。

```sh
w="$PWD/research/cache/219"
tail -n +2 "$w/freeze" | shasum -a 256 -c -
cd "$w"
shasum -a 256 -c labels.sha256
# 缺失時才執行，d 指向 freeze 中模型共同目錄
# ../218/fix1 detect a.mp4 b.mp4 i.mp4 n.mp4 q.mp4 r.mp4 x.mp4 --rtmpose "$d/RTMPoseX.mlmodelc" --people "$d/People.mlmodelc" --consensus true --out poses
cp ../../../Tools/Bench/natural219.swift natural/Sources/Natural/main.swift
cp ../../../Tools/TrackerEval/Sources/TrackerEval/Fixture.swift natural/Sources/Natural/
swift build --package-path natural --disable-sandbox -c release --scratch-path "$w/natbuild"
natbuild/release/Natural > trace
python3 ../../../Tools/Bench/natural219.py < trace > events.csv
python3 verify.py
```

驗算 1,020 幀共用偵測，32 事件 × 3 模式 × 6 幀共 576 筆。另以本機 verify.py 從逐幀紀錄重算連續鎖、首次成功、錯選、未鎖、失鎖及難辨，核對 96 個事件模式組合及誤差中位數。

## P2 點選未鎖診斷（開發回歸）

保留 bd57419 所載 48280c5 驗收。兩模式各 13 次未鎖完全重合，來自 4 人、5 次點選。每個事件從同一段開頭重播，同一手勢失敗可影響多個事件。逐格查看點選至其後五幀，疊上原偵測肩髖及點位。另在快取副本記錄 SubjectTap 候選、等待及結束狀態。兩模式逐幀相同。所有手勢都在遮擋前，無一到 150 ms 總逾時，亦無進入確認後才失敗。

目標及影響次數 | 原幀及像素 | 原偵測與拒絕證據 | 同幀開發點位及鎖定索引
---|---|---|---
N1 ×2 | 40 (157,248) | 7 人框。靠肩，右肩髖投影約 13 px，短於 16.2 px。另一側未命中。多人場景不可用壓縮軀幹起鎖，40 結束 | (182,260) #1
N2 ×2 | 40 (320,257) | 7 框。點在軀幹邊緣，右髖約 (329,246)。40、41 等待，42 仍無候選，超過 50 ms 空位等待期 | (344,241) #2
Q2 ×4 | 60 (452,206) | 2 框。點落前臂，肩髖約 y=157–175。60、61 等待，62 仍無候選，超過空位等待期 | (435,163) #0
B1 ×4 | 2 (110,263) | 5 框。前後兩人交界，#3、#2 距離 0.041、0.126，差 0.084 小於 0.15，即時拒絕 | (160,240) #3
XB1 ×1 | 68 (44,293) | 6 框。近上臂，#5 右肩髖中點距離約 0.54 軀幹長，無嚴格或弱命中，附近有軀幹，68 即拒 | (64,254) #5

目標本人均有候選偵測。主要限制為人工點位、投影縮短及重疊。無證據支持改身份安全規則。原評分器未記錄手勢終止，持續呼叫已結束手勢只會收到 nil。現停止重試，保留失敗幀及分母。stderr 另列片段、目標、模式、重現幀、點選幀、x、y、處理幀、框數、狀態及索引。先核對局部 234 筆，再核對全部 576 筆，原 stdout 逐位元組一致。

### 同快取對照

只在副本改上述五個點。影像、時間、事件、座標真值、門檻及分母不變。已看過偵測才選擇軀幹點，屬開發診斷，不能作獨立驗收或宣稱 SDK 提升。五次均於原幀鎖定，新增 N1@87、N2@76、B1@17、B1@41、XB1@84。Q2 仍四次難辨。每格為原點 → 開發點。

組別 | 模式 | 未鎖 | 錯選 | 難辨 | 恢復
---|---|---|---|---|---
清楚 25 | 自動 | 0→0 | 10→10 | 18→18 | 2→2
清楚 25 | 直接 | 13→0 | 0→0 | 17→14 | 3→8
清楚 25 | 預覽後 | 13→0 | 0→0 | 17→14 | 3→8
部分或模糊 7 | 自動 | 0→0 | 2→2 | 5→5 | 0→0
部分或模糊 7 | 直接 | 0→0 | 0→0 | 5→5 | 1→1
部分或模糊 7 | 預覽後 | 0→0 | 0→0 | 5→5 | 1→1

兩組三模式失鎖均為 0。無更改 SDK 或 CLI。核對 2.18 fix1-results 與入庫 auto-fix 全 558 行一致，未重跑偵測。93 片依自動、直接、預覽次序，身份 825、834、834 /846，修正側別 254、256、255 /282，原側別 147、150、147 /282。SDK 68、CLI 13、點選回歸 2 全過。iOS Release 無簽署編譯成功，無真機測試。

沿用上方 Swift 建置。於 research/cache/219 執行以下命令。p2/alt 使用獨立 labels 及指向原 poses 的連結。測試依賴本機快取。

```sh
natbuild/release/Natural >p2/trace 2>p2/audit
(cd p2/alt && ../../natbuild/release/Natural >trace 2>audit)
python3 ../../../Tools/Bench/natural219.py <p2/alt/trace >p2/alt/events.csv
python3 ../../../Tools/Bench/test_natural219.py
```

## P3 上鎖後失敗分析（開發回歸）

**未改善恢復率。** 8ad116c 開發點兩種點選失敗同為 17/25。逐幀核對每模式 102 筆，身份、量度、左右及誤差一致。保留 P1 原驗收、P2 對照及所有分母。新增評測器選項 `--wrist-audit`，分開記錄未選到姿勢、缺腕、低置信度、定位超界、顯示量度、換側及身份候選數。原本單一布林值無法區分未量度同換側。未改 SDK、模型或判準。

- 14 次有身份缺口。當中 4 次腕點曾合格但身份不連續，9 次身份缺口兼腕點全超界，1 次重現期全無獲選姿勢。餘下 3 次全程身份合格但腕點全超界。合計 4 + 9 + 1 + 3 = 17。
- 102 幀有 34 幀唯一配對，68 幀零配對，無多重配對。零配對中 63 幀所選肩髖最大誤差為 0.501–1.524，超過 0.50。其餘 5 幀為 B1@67 最後遮擋幀至重現後第 3 幀，追蹤器回報 geometryRejected，鎖 ID 仍在。
- 重現期 68 幀有 4 幀無獲選姿勢，64 幀有腕點，最低置信度 0.524，無單獨缺腕或低置信度。14 幀達位置門檻，50 幀超界，其中 B1@92 首幀亦未顯示量度。無換側旗標，對側腕最小誤差 0.630，無證據支持左右互換。無法據此排除原片鏡像。
- 逐格疊圖見 Q2@87 手標靠近掌背，首幀量度高約 11.5 px，容差只約 3.7 px。I@83 手標偏向腕旁地面，首幀量度相差約 10 px。N1@134 撐起時固定肩髖由合格變超界。B1@92 所選腕點偏左 77–115 px，畫面疑似跟到前排人物，無唯一身份匹配，按原規則不能確認錯選。故表中錯選零不代表全程跟對人。
- A@49 伸手時首幀量度比標記偏右 16.5 px，A@165 落手則偏左 11.3 px。腕錶、掌根與關節中心有差距。現有固定肩髖及線性插值手標無法可靠分離標註偏差與模型誤差。未見可安全通用嘅修正，無作座標補償、放寬門檻或以預測代替量度。

### 逐幀證據

身份欄由重現前兩幀至重現後三幀，1 為唯一配對，0 為無配對。其後四欄為所選姿勢嘅指定側原腕誤差，單位為標註軀幹長度。身份未確認時只作診斷，不計入正式位置統計。兩種點選共用下表。

事件 | 身份 | 首見 | +33 ms | +67 ms | +100 ms
---|---|---|---|---|---
A@49 | `111111` | 0.222 | 0.225 | 0.158 | 0.209
A@79 | `000000` | 0.138 | 0.163 | 0.065 | 0.070
A@133 | `011111` | 0.210 | 0.211 | 0.191 | 0.129
A@165 | `111111` | 0.144 | 0.168 | 0.104 | 0.129
N1@134 | `111100` | 0.134 | 0.157 | 0.188 | 0.226
N2@135 | `110000` | 0.170 | 0.207 | 0.229 | 0.268
Q2@87 | `000000` | 0.312 | 0.318 | 0.291 | 0.265
Q2@120 | `000000` | 0.180 | 0.166 | 0.152 | 0.127
Q2@147 | `100000` | 0.224 | 0.237 | 0.225 | 0.225
Q2@173 | `000000` | 0.330 | 0.353 | 0.330 | 0.317
B1@67 | `100000` | — | — | — | —
B1@92 | `000000` | 0.978 | 1.055 | 1.422 | 1.437
B2@68 | `000000` | 0.089 | 0.099 | 0.059 | 0.061
B2@94 | `000000` | 0.043 | 0.066 | 0.058 | 0.073
I@36 | `001100` | 0.059 | 0.047 | 0.041 | 0.038
I@83 | `111111` | 0.184 | 0.190 | 0.186 | 0.188
I@107 | `010000` | 0.123 | 0.122 | 0.117 | 0.120

### 前後核對

先局部重播 A、B1、I，再重播原點及開發點。各自 576 筆 trace 及 96 筆事件 CSV 同相應基線逐位元組一致。下表每格前後相同。位置係首見有效樣本中位數（有效數），時間係成功事件由首見至恢復嘅畫面時間。失敗只觀察至 100 ms。

點位及組別 | 模式 | 恢復 | 錯選 | 難辨 | 未鎖 | 位置 | 時間
---|---|---|---|---|---|---|---
原點清楚 | 自動 | 2/25 | 10 | 18 | 0 | 0.144（5） | 0 ms
原點清楚 | 直接 | 3/25 | 0 | 17 | 13 | 0.116（8） | 0 ms
原點清楚 | 預覽後 | 3/25 | 0 | 17 | 13 | 0.116（8） | 0 ms
開發點清楚 | 自動 | 2/25 | 10 | 18 | 0 | 0.144（5） | 0 ms
開發點清楚 | 直接 | 8/25 | 0 | 14 | 0 | 0.073（14） | 0 ms
開發點清楚 | 預覽後 | 8/25 | 0 | 14 | 0 | 0.073（14） | 0 ms
兩點位部分或模糊 | 自動 | 0/7 | 2 | 5 | 0 | 無（0） | 無
兩點位部分或模糊 | 直接 | 1/7 | 0 | 5 | 0 | 0.334（2） | 0 ms
兩點位部分或模糊 | 預覽後 | 1/7 | 0 | 5 | 0 | 0.334（2） | 0 ms

本輪重新編譯 Natural Release，4/4 評測回歸通過。只重播已凍結偵測。舊 93 片重新核對 558 行快取一致。SDK、CLI 及裝置工程無變動，沿用 P2 的 68/68、13/13 及 iOS Release 成功紀錄，無重跑或真機驗證。

沿用上方建置及本機快取。p3/orig、p3/alt 分別使用原 labels、P2 開發 labels 及相同 poses。從 research/cache/219 執行。

```sh
for run in orig alt; do
  (cd "p3/$run" && ../../natbuild/release/Natural --wrist-audit >trace 2>audit)
  python3 ../../../Tools/Bench/natural219.py <"p3/$run/trace" >"p3/$run/events.csv"
done
python3 ../../../Tools/Bench/test_natural219.py
```

## P4 原清楚組逐幀重標（開發重評）

以 613c1ff 的 P3 快取為對照。25 件 × 6 幀，兩套點位各跑三模式。900 行重播的選人、鎖、失鎖及量度可用狀態全部與舊紀錄一致。**改變來自標註及評分參照，不能解讀為追蹤器改善。** 保留 P1–3，包括另外 7 件部分或模糊事件的舊結果。

### 標註及限制

只取身份、片段、側別及原重現幀 v，隨機排序。使用 640×360 原片裁圖、座標格及放大圖，隱藏舊座標、模型輸出、分數及舊疊圖。按衣着和位置認人。逐幀標近側肩髖中心，按原側別取指定遠側腕的手掌與前臂交界。新點自檢後凍結，再讀舊資料。之前已接觸結果，無第二人覆核，不能視為獨立盲審或新驗收。

- v−2 至 v+3 共 77 幀可見、24 幀部分可見（腕心近似）、49 幀遮擋或不清（留空）。無插值或隱藏腕估算。R@89 在 v−1 已部分可見。保留 v，不提前計分。
- v 當幀只有 R@89、XB1@84 標為可見，其餘 23 件只屬部分可見。按凍結方法，有標點即計，保留原 25 件分母。「清楚」只指原分組。部分腕心精度有限，尤其接近門檻時。
- 肩髖由衣物輪廓估計。I、B 系列多人重疊，身份與髖位有疑問。A 衣袖遮擋肩髖，N、Q 透視縮短。無法確定上述解剖中心真值。下表難辨按候選規則計算，與人工疑慮分開。
- 以當幀肩髖距離為單位，取代固定軀幹和腕端點線性插值。置信度 ≥0.30，唯一候選肩髖各誤差 ≤0.50，由 v−2 起連續同鎖匹配，v 至 v+3 有未交換的有效量度且腕誤差 ≤0.10 才恢復。錯選、難辨統計至首次成功或窗末，可重疊。

### 同事件前後比較

各行分母 25。匹配指 v 當幀有鎖並選中唯一目標。腕誤差為當幀匹配且有有效座標的中位數（樣本數），前後樣本不同。所有模式失鎖均為 0。

點位及模式 | 恢復 | 匹配 | 難辨 | 錯選 | 未鎖 | 腕誤差
---|---|---|---|---|---|---
兩套自動各自 | 2→6 | 5→10 | 18→4 | 10→13 | 0→0 | 0.1442 (5)→0.1370 (10)
原點直接 | 3→12 | 8→12 | 17→4 | 0→0 | 13→13 | 0.1155 (8)→0.0865 (12)
原點預覽後 | 3→12 | 8→12 | 17→4 | 0→0 | 13→13 | 0.1155 (8)→0.0865 (12)
開發點直接 | 8→17 | 14→23 | 14→4 | 0→0 | 0→0 | 0.0726 (14)→0.0883 (23)
開發點預覽後 | 8→17 | 14→23 | 14→4 | 0→0 | 0→0 | 0.0726 (14)→0.0883 (23)

- 自動新增 A@49、79、133、165，無倒退。兩種點選在兩套點位均新增上述四件及 B2@68、94、I@36、83、107。原點無倒退。開發點另新增 N2@135，失去 N1@87。
- 原成功均在 v。重評自動、原點、開發點分別有 3、9、14 件在 v 恢復。各模式 A@49、165 在 +2，A@133 在 +3，其餘無延遲成功。
- 開發點餘下 8 件。B1@67、92 在 v 無唯一目標。N1@87、134 在 v 及 +1 腕誤差已超界，+2 起無唯一目標。Q2@87、120、147、173 的 16 個評分幀腕誤差均超界（0.160–0.265）。無法單靠此重評分離人工標點和模型誤差。

### 本機重現及驗算

研究資料只在 research/cache/219/p4。points 各欄為身份、v、相對幀、肩 x y、髖 x y、腕 x y、可見性。SHA-256 如下。

~~~
1510e2bab606057768b76cde0f83b00ce5ee6545288e772e91571cda5662da90  order
7d97cd62f250dc09df971bdf0ed6eddb904faa87c247c5e44ff95de948fcfa44  points
64fae4350304779ffc1d42be92c99f5f2b97ec80a2d333180dc15f7b762ff51d  method
~~~

按上文複製新版評測源碼及建置 Natural Release。從 research/cache/219 執行，沿用 p4/orig 及 p4/alt 內指向對應 P3 labels 和同一 poses 的連結。

~~~sh
(cd p4 && shasum -a 256 -c frozen)
for run in orig alt; do
  (cd "p4/$run" && ../../natbuild/release/Natural --frame-labels >trace 2>audit)
  python3 ../../../Tools/Bench/natural219.py <"p4/$run/trace" >"p4/$run/events.csv"
done
python3 p4/check.py
python3 ../../../Tools/Bench/test_natural219.py
~~~

本機 Python 逐事件另算連續匹配、恢復幀、錯選、失鎖、未鎖、難辨及首幀誤差，與 CSV 吻合。原測試 4/4、新測試 1/1 通過。只重播快取，無重新偵測、模型或追蹤器修改。

## P5 新片驗收，分開部分可見及清楚可見

**樣本未達標。** 4 條新片，按畫面分辨 5 人、10 次自然腕部遮擋。距 10 人、30 次差 5 人、20 次。10 次均先部分後清楚，直接清楚、只見部分、始終未清楚或可見性不確定各 0。當中 4 人、8 次具完整身份及腕心參照，距目標差 6 人、22 次。A1 正面髖部被遮，B1 髖部出框，兩次腕心清楚但無法核實身份。兩次均保留在總分母，無成功或定位精度。未觀察到嘅可見性類別只做程式邊界測試。

模式 | 全部確認成功 | 完整參照成功 | 完整參照失敗 | 身份缺標 | 未鎖 | 失鎖 | 錯選 | 難辨（含缺標） | 首清楚腕誤差中位數（有效數）
---|---|---|---|---|---|---|---|---|---
自動 | 7/10 | 7/8 | 1 | 2 | 0 | 0 | 1 | 3 | 0.0712（7）
直接點選 | 7/10 | 7/8 | 1 | 2 | 0 | 0 | 0 | 3 | 0.0704（8）
預覽後點選 | 7/10 | 7/8 | 1 | 2 | 0 | 0 | 0 | 3 | 0.0704（8）

三模式均有 6 次首清楚幀即成功（A2–4、M1、F1–2），F3 延遲 1 幀即 33.3 ms，誤差由 0.1047 降至 0.0928。成功中位數 0 ms。其餘 3 次至 100 ms 未確認恢復。多人 C1 自動起初選 #1，唯一匹配為 #7。兩種點選首清楚腕誤差均為 0.0583，但第 20 幀未能唯一配對，連續性失敗。錯選同難辨可重疊。無法用未鎖為零推斷全程跟對人。

### 判準及凍結

沿用 8e5b48c 工作樹、48280c5 追蹤器及原模型，核對 CLI、模型及權重雜湊。先定判準，再按未疊加輸出嘅原畫面逐格檢視。分兩批，各批先凍結原片摘錄、目標、左右側、點選、可見性及逐格參照，再自行偵測一次，三模式共用。第二批搜尋前已見首批結果，無改標、調參或按成績挑選事件。兩批均未用作開發調參。單人標註，非外部盲審。透視、衣物、動態模糊、30 Hz 取樣及來源是否鏡像仍有不確定性。多個事件來自同一人，不能視作獨立參加者。Mac 離線影片時間，無真機延遲結論。

- H 為腕關節被遮，仍可能見手指。至少兩個連續 H。P 只見腕部邊緣或部分交界。U 為無法判別。H、P、U 一律無腕心座標，無插值，不計位置或成功。C 須可辨認手掌與前臂交界及腕心，逐幀實標。首次 P 只計遮擋後至首次 C 之前。直接 C 無 P，無 C 不記清楚時間或間隔，留在 manifest。
- 由遮擋前最後可見幀至首次成功或窗末，要求同一非空鎖及唯一身份配對。逐幀近側肩髖置信度各 ≥0.30，誤差各 ≤0.50 當幀軀幹長。缺肩髖不得過關。首次 C 至 +3 幀含首尾，只計 C。原腕量度置信度 ≥0.30，誤差 ≤0.10，須有 smoothed 量度及無換側。位置統計只取首 C 已鎖並選中唯一配對嘅有效量度，與連續身份成功分開計。
- A 黑衣單人，鏡頭繞行。F 戴口罩、背負藍色槓片。兩者近左肩髖、遠右腕。B 紋身黑衣，C 前排黃紋黑帽，M 前排紅短褲，均近右肩髖、遠左腕。按人體朝向及衣物連續性判側，無翻轉。按左上原點、640×360 點選，A 第 4 幀 (401,178)，B 第 18 幀 (113,158)，C 第 15 幀 (180,202)，M 第 54 幀 (201,154)，F 第 30 幀 (294,163)。自動及預覽保留摘錄起始畫面，包括 M、F 點選前切鏡。

幀號從摘錄零起算，時間為來源起秒加幀號除 30，精度受轉幀影響。

事件 | H 幀 | 首 P 幀 / 原片秒 | 首 C 幀 / 原片秒 | 間隔幀 / ms
---|---|---|---|---
A1 | 16–21 | 22 / 110.733 | 24 / 110.800 | 2 / 66.7
A2 | 55–68 | 69 / 112.300 | 71 / 112.367 | 2 / 66.7
A3 | 90–113 | 114 / 113.800 | 116 / 113.867 | 2 / 66.7
A4 | 141–159 | 160 / 115.333 | 163 / 115.433 | 3 / 100.0
C1 | 20–23 | 24 / 33.800 | 28 / 33.933 | 4 / 133.3
B1 | 25–29 | 30 / 25.000 | 31 / 25.033 | 1 / 33.3
M1 | 77–83 | 84 / 40.800 | 88 / 40.933 | 4 / 133.3
F1 | 46–47 | 48 / 176.600 | 51 / 176.700 | 3 / 100.0
F2 | 88–89 | 90 / 178.000 | 93 / 178.100 | 3 / 100.0
F3 | 131–132 | 133 / 179.433 | 136 / 179.533 | 3 / 100.0

### P5 來源

親自搜尋 DVIDS push-up challenge、physical fitness test、hand release pushup、pushup record 等。先排除 P1–4、2.18、Commons、Penn 及明顯同場重剪或已用參加者，如 1031652、977887。26 個新候選，19 條完整下載。逐頁核對 PUBLIC DOMAIN，遵守 [DVIDS 使用限制](https://www.dvidshub.net/about/copyright)。逐檔 SHA-256 去重並比對上輪 24 個原檔，另按場景、人物及動作篩查。無法保證辨出所有重剪。每秒抽幀最多首 64 秒，再查候選區間及部分長片後段。下列判斷限已看段落。只保留本機研究副本，無再發佈。

來源 | 片段或篩選結果 | 原檔 SHA-256
---|---|---
[996766](https://www.dvidshub.net/video/996766/1st-mission-support-command-conduct-army-fitness-test) | 低光及遠景 | `93bc09c487cb15a624c30ff6accd20a473b14f42d0e73e9994dae996b4536d14`
[56744](https://www.dvidshub.net/video/56744/sustainer-challenge-b-roll) | 非完整掌上壓鏡頭 | `603d68e8ed438340de83ca935828e6921a0ff63582923e6909d775abb2f71d03`
[767106](https://www.dvidshub.net/video/767106/fit-fight) | A 110–116 秒，正面轉側面及後斜，Brittni Capozzi | `5f2fa7f23fe46491f2a8657c63c0280318b7ca43e5d7f61317dc4e2bd2c0a367`
[89244](https://www.dvidshub.net/video/89244/air-force-news-fitness-challenge) | 無可用已核准 MP4 | —
[120248](https://www.dvidshub.net/video/120248/spotlight-korea-push-up-challenge) | 無可用已核准 MP4 | —
[986231](https://www.dvidshub.net/video/986231/mcas-iwakuni-hhs-vs-jmsdf-friendly-competition) | 拔河等項目 | `fb7e2f0a993aec9cd566074fde96a72c6dbcfb5cd0d9f21dbbe3fb7fbf4cc710`
[904875](https://www.dvidshub.net/video/904875/sustainment-soldiers-celebrate-marne-birthday-with-fitness-challenge) | 夜景及遠景 | `679e408308b7a5ccbdb6f97876de04f9629a985f7acf287bac107afedfa3f4b1`
[551828](https://www.dvidshub.net/video/551828/spiderman) | 無清楚完整遮擋 | `3a3ff470a0c8cd8ed1a7ed7b49f585fa453b000fcd75f3c4ecfd31a0cf4f3fd0`
[749687](https://www.dvidshub.net/video/749687/cofit-19-challenge-day-11) | 轉換平板支撐 | `d185bd0871661e1ffb5a604e438f9123902e7caa79059e4ca93faf0ae3dd67d9`
[345411](https://www.dvidshub.net/video/345411/army-physical-fitness-test) | 低光 | `2d10435fa5e5105775012efad670b9eecbcb8ead4a4ce1088902fe0d68ae766b`
[957989](https://www.dvidshub.net/video/957989/41st-fab-soldiers-conduct-expert-physical-fitness-assessment) | 超下載上限，未重試 | —
[898506](https://www.dvidshub.net/video/898506/us-army-best-squad-competition-day-1-expert-physical-fitness-assessment-b-roll) | 超下載上限，未重試 | —
[956260](https://www.dvidshub.net/video/956260/broll-setaf-af-conducts-lions-legacy-physical-training-event) | B 24–29、C 33–38 秒，多人對拍，Olivia Ward | `29be6ee88dfb0bfec105a5eb429332824a1ac26c207ca93c2ebad1a8dc8b4383`
[606555](https://www.dvidshub.net/video/606555/german-armed-forces-proficiency-badge-fitness-test-and-army-physical-fitness-test) | 夜景 | `16de5b5012f899b23635e45359e733871a7a45ddafdc4e2a15a46783ec2a2078`
[847170](https://www.dvidshub.net/video/847170/fuerzas-comando-2022-physical-conditioning-test) | 超下載上限，未重試 | —
[855352](https://www.dvidshub.net/video/855352/b-roll-recruit-physical-fitness-testing-us-coast-guard-training-center-cape-may) | 超下載上限，未重試 | —
[1003231](https://www.dvidshub.net/video/1003231/21st-theater-sustainment-command-best-squad-competition-2026-expert-physical-fitness-assessment-reel) | 畫面太暗 | `2d482c9389ec8e2fbbe569cb47560db0a3bd5f022bffc39de86595dedc136aa1`
[924219](https://www.dvidshub.net/video/924219/competitors-take-part-fuerzas-comando-physical-test) | 超下載上限，未重試 | —
[311521](https://www.dvidshub.net/video/311521/pushup-record) | 遠景及訪問 | `85c2c3db2baecb6b9f6936c236c4ae6b1893a7d291683d76bc3aaf28650535df`
[427992](https://www.dvidshub.net/video/427992/us-marines-fatigue-bodies-fire-weapons) | 裁走腕部 | `f25ed637b5e3758149d0bcdbd9b8042cb13e940a217934f5dd3b2625901e5009`
[774050](https://www.dvidshub.net/video/774050/banded-push-ups-fitness-workout) | 遠腕持續難辨 | `2dd332cb4273096018a4cccef045cad3704e1eb96772794cd4b7072a7d798376`
[825278](https://www.dvidshub.net/video/825278/2-minute-hand-release-pushup) | 無清楚遮擋週期 | `539deffcd2da1021909a3d306012576bc76e36f077bdc3207494deb7ce2f7cf9`
[795320](https://www.dvidshub.net/video/795320/acft-hand-release-pushup) | F 175–180 秒，負重斜側，Christopher Snell | `c1630c7859d1d4ebec51911311a463d754afb5d0afa36ac65e594015fb5f8b40`
[590254](https://www.dvidshub.net/video/590254/bi-annual-eagle-challenge) | 其他運動 | `c954c23ff4cb30cb05ac235fda45e769392f563f0ea8a6332c8eaf52cc40dbc1`
[143749](https://www.dvidshub.net/video/143749/pushup-challenge) | M 38–44 秒，多人斜側，Nicole Branch | `84fdd23b74d05ab5e8df23749fd5473b053ee0c27b837c167c7dd3f78b70dc7b`
[1028599](https://www.dvidshub.net/video/1028599/usafa-pushup-record-attempt) | 空拍過遠 | `9a1ad3c59ae5703968981f2c5d9177f250dca5f5b27baab1acb3c3e38841a485`

### P5 本機重現

首批 points SHA-256 為 `6e94e4a6fe6e42785dffb35ff9073f440b9a18bda41c73c2e15f5ace1634c4f4`，第二批為 `0e99c303d40d3c6c6e74af49c7ebf77d1e7d05e52dd70df8b78dafcf7ed526a8`。各批 frozen 另記 protocol、subjects、影片及來源表雜湊。先依 P1 建置新版 Natural。使用本機已凍結嘅 810 幀新偵測，無需重抓或再推理。

~~~sh
p="$PWD/Tools/Bench"
python3 -B "$p/test_visibility219.py"
cd research/cache/219
python3 -B "$p/test_natural219.py"
runner="$PWD/natbuild/release/Natural"
for batch in p5 p5/moreclips; do
  (set -e
   cd "$batch"
   shasum -a 256 -c frozen
   python3 "$p/visibility219.py" prepare
   "$runner" --visibility >trace 2>audit
   python3 "$p/visibility219.py" score <trace >events.csv)
done
(cd p5 && python3 verify.py)
~~~

本機另算 162 個參照幀 × 3 模式共 486 筆，核對 30 個事件模式組合、缺值、身份、誤差及恢復時間。P5 邊界測試 5/5、舊評測快取測試 5/5。只改評測及報告，無重跑 SDK、CLI 或 iOS 編譯。

## P5 補樣本（保留上面原驗收）

**樣本及恢復率均未達標。** 新增 4 人、11 次，全部具完整參照。連同原 5 人、10 次共 9 人、21 次。原 A1、B1 缺髖，保留在總數。完整可評由 4 人、8 次增至 **8 人、19 次**，距目標差 **2 人、11 次**。原三模式各 7/8。現有完整分母要至少 18/19 先達 90%，自動差 4 次，兩種點選各差 7 次。

批次 | 模式 | 全部確認成功 | 完整參照成功 | 完整失敗 | 缺標 | 錯選 | 未鎖 | 失鎖 | 難辨 | 成功延遲分布（幀 0/1/2/3） | 首清楚腕誤差中位數（有效數）
---|---|---|---|---|---|---|---|---|---|---|---
新增 | 自動 | 7/11 | 7/11（63.64%） | 4 | 0 | 0 | 0 | 0 | 4 | 6/1/0/0 | 0.0606（10）
新增 | 直接點選 | 4/11 | 4/11（36.36%） | 7 | 0 | 0 | 4 | 0 | 4 | 3/1/0/0 | 0.0669（6）
新增 | 預覽後點選 | 4/11 | 4/11（36.36%） | 7 | 0 | 0 | 4 | 0 | 4 | 3/1/0/0 | 0.0669（6）
合計 | 自動 | 14/21 | 14/19（73.68%） | 5 | 2 | 1 | 0 | 0 | 7 | 12/2/0/0 | 0.0709（17）
合計 | 直接點選 | 11/21 | 11/19（57.89%） | 8 | 2 | 0 | 4 | 0 | 7 | 9/2/0/0 | 0.0704（14）
合計 | 預覽後點選 | 11/21 | 11/19（57.89%） | 8 | 2 | 0 | 4 | 0 | 7 | 9/2/0/0 | 0.0704（14）

成功延遲中位數全部 0 ms，最長 33.3 ms。失敗不填延遲。腕誤差以當幀近側軀幹長為單位。難辨含缺標，可與錯選或未鎖重疊。

- S1、N1、N4 三模式首清楚即成功。N2 三模式由 0.1164 降至 0.0942，下一幀成功。
- 自動另有 T1、T2、T4 首清楚成功。兩種點選 T1–4 共用 f78 同一點，當幀有一個候選但點選被拒。各模式 4 次未鎖源於同一次點選，無重點或改標。
- S2、T3、Z1、N3 三模式分別於 f102、207、70、644 首次無法唯一配對。S2 首清楚誤差僅 0.0879，仍因身份連續性失敗。T3 同時涉及點選未鎖。難辨不等於已證實追錯人。

### 補樣本方法及逐事件時間

基線 `6a76675`。沿用 P5 模型、追蹤器、點選流程、身份連續性與首清楚起 100 ms 門檻。目標先定新增至少 6 人、22 次完整參照。三批 DVIDS 及其他候選篩完才凍結，一次過推理。未按成績增刪。舊 10 次沿用兩批已驗快取。新片 640×360、30 Hz、無另行鏡像。N 原片先裁走上下黑邊（720×404，原點 0,38）。原片鏡像史無法獨立確認。

按原畫面逐幀標近肩髖。腕關節全遮至少兩幀，手指可露出。只見腕邊緣記 P，掌與前臂交界及腕心可辨才記 C。非 C 腕心留空。新 11 次均先 P 後 C，直接清楚、僅部分、未清楚或不確定各 0。以下列近側及待測遠腕，點選用片段零起幀及像素。

- S 棕衫向右，近右測左，f1 (132,210)。
- T 黑色 ARMY 衫向左，近左測右，f78 (381,162)。伸手及回掌分別經過頭部後方，每次須重新可見再遮擋。
- Z 黑衫向右，紅衫監考員旁，近右測左，f40 (290,140)。
- N 戴眼鏡向右，近右測左。N1–4 分別 f426 (240,45)、f519 (329,105)、f615 (350,113)、f915 (423,125)。按連續動作區間分開點選。切鏡中途才見手腕而無遮擋前參照嘅片段不入組。

幀號相對片段，秒數按原片起點加幀號除以 30。T 由 92、100 秒兩段合併，239 + 29 幀，首幀各偏約 33 ms。表列名義時間，T4 遮擋中跨接點，原片時間可偏約 67 ms。評分用合併後連續 30 Hz 幀，T4 首清楚及整個恢復窗均在接點後。末欄為等待腕心清楚嘅時間，與恢復延遲分開。

事件 | 全遮幀 | 首 P 幀 / 秒 | 首 C 幀 / 秒 | 間隔幀 / ms
---|---|---|---|---
S1 | 29–38 | 39 / 8.300 | 42 / 8.400 | 3 / 100.0
S2 | 103–108 | 109 / 10.633 | 112 / 10.733 | 3 / 100.0
T1 | 99–115 | 116 / 95.867 | 119 / 95.967 | 3 / 100.0
T2 | 140–156 | 157 / 97.233 | 160 / 97.333 | 3 / 100.0
T3 | 194–211 | 212 / 99.067 | 214 / 99.133 | 2 / 66.7
T4 | 231–242 | 243 / 100.100 | 246 / 100.200 | 3 / 100.0
Z1 | 71–135 | 136 / 4.533 | 138 / 4.600 | 2 / 66.7
N1 | 448–475 | 476 / 71.867 | 482 / 72.067 | 6 / 200.0
N2 | 554–576 | 577 / 75.233 | 582 / 75.400 | 5 / 166.7
N3 | 635–644 | 645 / 77.500 | 649 / 77.633 | 4 / 133.3
N4 | 965–1000 | 1001 / 89.367 | 1007 / 89.567 | 6 / 200.0

### 補樣本來源及篩選

搜尋 hand release、Army Fitness Test、Murph、BUD/S、push-ups 等。先排除舊清單、開發片、同場重剪及疑似同人。DVIDS 54 個新網址，35 個完整原檔。逐頁檢查 PUBLIC DOMAIN，沿用 [DVIDS 使用限制](https://www.dvidshub.net/about/copyright)。其餘無可用來源或未完成下載，包括超過單檔 190 MB 上限。未重試。每秒抽幀最多首 64 秒，再查部分長片後段及候選區間。篩選結論只限查看範圍。只作本機研究，未再發佈影片。

來源 | 片段或篩選結果 | 原檔 SHA-256
---|---|---
[美國海軍 BUD/S，Commons](https://commons.wikimedia.org/wiki/File:Navy-seal-buds-training-push-ups.ogv) | 美國聯邦政府公有領域，N，56–92 秒 | `1dfb314d9c266893ddd59be4f48982066605b673a4ccd1ebf54cc69266e2b666`
[Mixkit 731](https://mixkit.co/free-stock-video/man-doing-push-ups-731/) | Free License，正面雙腕持續可見 | `1f7c6e7e2c7557a620daef1d1bba5cc19a5e10990cae37a3cbbaea4e3815306f`
[49226](https://www.dvidshub.net/video/49226/1-3-charlie-company-olympics-high-crawl-and-push-ups) | 無合用 MP4 或未完整取得 | —
[465475](https://www.dvidshub.net/video/465475/combat-fitness-test) | 其他動作 | `9f1bb4937da8824cf5ad9202d30c41f82a86e6689c45147125b4ead6dec0f9fe`
[1000522](https://www.dvidshub.net/video/1000522/best-squad-day-5) | 無合用 MP4 或未完整取得 | —
[74076](https://www.dvidshub.net/video/74076/physical-training) | 無合用 MP4 或未完整取得 | —
[884308](https://www.dvidshub.net/video/884308/national-police-week-warrior-challenge-social-media-video) | 剪接 | `7bafcf2b860940d7e38b6a380c96e2a802d460d36b26fdeb8f0776b806913f4e`
[1033174](https://www.dvidshub.net/video/1033174/593rd-csc-soldier-nco-quarter-competition-combat-fitness-test) | 夜景，手部不清 | `d33d24135055c8601234a513460d7d7b453b595a0ab9754345248e315161ddf5`
[963275](https://www.dvidshub.net/video/963275/dragoon-week-2025-squad-physical-training-competition) | S，7–17 秒 | `c6197d0aea904082ac03fd0e566f3bf5b1223e786b868b03580ca634c03d5892`
[918029](https://www.dvidshub.net/video/918029/b-roll-setaf-af-best-squad-competition-acft) | 無合用 MP4 或未完整取得 | —
[1019056](https://www.dvidshub.net/video/1019056/air-university-takes-heritage-workout-1-birth-air-force-b-roll) | 無合用 MP4 或未完整取得 | —
[961882](https://www.dvidshub.net/video/961882/v-corps-bsc-2025-acft) | 無合用 MP4 或未完整取得 | —
[1005376](https://www.dvidshub.net/video/1005376/t2com-best-squad-competition-2026) | 特寫切鏡 | `818ceaa04d6bab8cfd7eed02560e5237e87ee3497fcf5bf87d1776aa6b9c5e90`
[922120](https://www.dvidshub.net/video/922120/v-corps-best-squad-competition-2024-acft-b-roll) | 26–33 秒遠腕或髖不全 | `98b5187d4f3f1c01e23c89d78dc1f69d5b0c883f861e801a6bc15cb8e56c95ac`
[844649](https://www.dvidshub.net/video/844649/ivy-week-best-acft) | 平板支撐 | `5859522c3d746cb54a8e6696b319ab97d1c75cafed4f191d5e647d35ad43a34b`
[695515](https://www.dvidshub.net/video/695515/army-combat-fitness-test-hand-release-push-up) | T，92–101 秒 | `a649fbca13c7fc2bc3a1d227e417a2a340afb1904f682ad65c9631dd226a2c6a`
[947417](https://www.dvidshub.net/video/947417/b-roll-us-army-foreign-area-officers-take-army-combat-fitness-test) | 無合用 MP4 或未完整取得 | —
[840609](https://www.dvidshub.net/video/840609/iron-soldier-acft) | 夜景 | `9b2d8e27788b0b992e1475f640ccf2db7ee916843355322013009bb00896adf7`
[338754](https://www.dvidshub.net/video/338754/murph) | 43–47、67–73 秒等，手腕持續可見、全遮不足兩幀或切鏡 | `406612f60d141498ae5d0c8e9d0e1493922b4540632f891773b3cce7101fc4f5`
[799315](https://www.dvidshub.net/video/799315/camp-arifjan-hosts-memorial-day-murph-challenge) | 平板支撐 | `fbc9c3393dac105de36f338d4a9c9a1a12277fd9d43d1c2f0553463129beca5f`
[799661](https://www.dvidshub.net/video/799661/murf-challenge-video) | 抽看片段未見完整可辨週期 | `2275243a6bf2de556292eee722e874472ba340266010f0d077b4869f6b5ccd96`
[884919](https://www.dvidshub.net/video/884919/building-teams-4th-infantry-division-intelligence-staff-murph-challenge) | 抽看片段未見完整可辨週期 | `e650bef31e1fe5059ce45bf6eba45213adb3db93c8b0811977f5c771510bccc1`
[947100](https://www.dvidshub.net/video/947100/hero-workout-day) | 抽看片段未見完整可辨週期 | `0376b482ee5b45ddf0e016d5ee0787b8a16d8dfe1520d3ec5993dfc56c3bf5a7`
[937318](https://www.dvidshub.net/video/937318/sere-selection-murph-challenge-stringer) | 無合用 MP4 或未完整取得 | —
[845973](https://www.dvidshub.net/video/845973/yokota-murph-challenge) | 抽看片段未見完整可辨週期 | `83529c445889c67369005ac49cf6e59cb7fdc22092b00fb6a4fb6746f36e9ffc`
[757340](https://www.dvidshub.net/video/757340/mfr-murph-challenge) | 抽看片段未見完整可辨週期 | `2428cb24fcd6d10588ebf2431f0cb981b37c9155352ff9f9a99fe5f5523dce38`
[796325](https://www.dvidshub.net/video/796325/armis-memorial-day-murph) | 抽看片段未見完整可辨週期 | `6afbf0501bb4275ca673bfea7a29163ce5bd0bdee585d0720422852e0476937d`
[844527](https://www.dvidshub.net/video/844527/guardians-granite-state-fitness-competition-hosted-nh-army-national-guard) | 無合用 MP4 或未完整取得 | —
[415755](https://www.dvidshub.net/video/415755/special-forces-physical-fitness-test) | 持續受旁人遮擋 | `a9138a4129202b640abcfb5c7694efb1547eb58eb2dbc3d699c5c7abd479347e`
[154526](https://www.dvidshub.net/video/154526/fit-duty-boot-camp-workout-prt) | 長片另查 390–600、959–970 秒等，手一直可見、遠景或其他動作 | `ace123155ca64e6d032d30dd88c4bcafba16e8308de5f6977dcba09035cf66d8`
[906517](https://www.dvidshub.net/video/906517/recruit-takeover-official-physical-fitness-assessment) | 人物細小 | `1f05573fe95584c52d232e07f65908cd240dcee1d23f916450a15756ac825861`
[907770](https://www.dvidshub.net/video/907770/battle-axe-competition) | 遠景低光 | `cb465b7c0d188480fe181a4fd8111bbfd6be073822064f845587b3aaff929ddf`
[789708](https://www.dvidshub.net/video/789708/pft-training) | 引體上升 | `f4c7fc790318dcf72387d1c7e5b80af2d1867b567b79b94aab7934f7634be99f`
[940059](https://www.dvidshub.net/video/940059/fort-bliss-soldiers-put-test-during-e3b-event) | 抽看片段未見完整可辨週期 | `2379b7c245620228d3898056567cd9eefc674e48aaeae1023ab5652a17d54b91`
[922772](https://www.dvidshub.net/video/922772/v-corps-best-squad-competition-epfa-expert-physical-fitness-assessment) | 無合用 MP4 或未完整取得 | —
[922236](https://www.dvidshub.net/video/922236/2024-region-vii-best-warrior-competition-physical-assessment) | 無合用 MP4 或未完整取得 | —
[893940](https://www.dvidshub.net/video/893940/2023-army-reserve-expert-soldier-badge-day-1) | 無合用 MP4 或未完整取得 | —
[1023063](https://www.dvidshub.net/video/1023063/b-roll-dark-knight-competition-tests-military-police-soldiers-latvia-sept-7-11-2026) | 無合用 MP4 或未完整取得 | —
[992795](https://www.dvidshub.net/video/992795/ready-new-aft-heres-you-need-know) | 直片未見完整事件 | `f01689b86cc1134802612b29c191c3fcb3c7030f181cb336ef4e339845f8afd4`
[871614](https://www.dvidshub.net/video/871614/setaf-af-january-24-2023-acft) | 動態模糊 | `8b6f2ed6ce7da8c28b6dd512ea402242eb54cead2c1566ce5a3800bd31edfb4d`
[861489](https://www.dvidshub.net/video/861489/85th-us-army-reserve-support-command-agr-acft) | 前景器材及草地遮擋 | `5bec188a3bd7827e3252d638496be3e83cbc472a616814a836f6a491c20bcada`
[854284](https://www.dvidshub.net/video/854284/us-army-forces-command-best-squads-compete-acft-lrc-and-gfg-b-roll) | 夜景 | `2c0758965be5a4c44dfad511a4ef2319747a3ea853b706aafb6aab7085048d52`
[878662](https://www.dvidshub.net/video/878662/usag-benelux-best-warrior-competition-acft-b-roll) | 無合用 MP4 或未完整取得 | —
[663972](https://www.dvidshub.net/video/663972/us-army-reserve-soldiers-experience-acft-first-time-b-roll) | 67 秒側面切至正面 | `cae20a7c3929a82ddd331596df605d2e9ff5f24a2f18381521185fceae5df8f6`
[881938](https://www.dvidshub.net/video/881938/army-combat-fitness-test) | 15–18 秒兩人切鏡，欠遮擋前參照 | `7acd9beea4d96060750e16087a8fc98c1886d8e82fc2b469408566d3cdfc527f`
[844670](https://www.dvidshub.net/video/844670/army-combat-fitness-test) | 訪問穿插運動 | `5de8a0b490e3f53e33a7280365ecda1c13b776eaef0ed07fec458e1f5abbb775`
[764569](https://www.dvidshub.net/video/764569/orw-acft-train-trainer) | 遠景 | `181d7009d37941cd8f68f469973830beba9e593dcdcbdeb66d5d9432e511deaf`
[657143](https://www.dvidshub.net/video/657143/caribbean-geographical-command-troops-train-acft) | 未見完整週期 | `e687eb96e0f2432ee9e633067859c9a1cfbb2d1d7a0d7b54e1e375ffc090a710`
[972789](https://www.dvidshub.net/video/972789/usasoc-best-squad-competition-aft) | 無合用 MP4 或未完整取得 | —
[974157](https://www.dvidshub.net/video/974157/usaeur-af-best-squad-competition-2025-army-fitness-test) | 夜景及平板支撐 | `3e40848d47aa668196de9a741fd7db9135e4bef8f2b84d9b0b483d704d9b41a3`
[970714](https://www.dvidshub.net/video/970714/competitors-undertake-army-fitness-test-2025-national-best-warrior) | Z，0–7 秒 | `f8e202212665f14faafb49d178d121cc0b89c269ec2ef74523d59769b22c069c`
[987547](https://www.dvidshub.net/video/987547/iron-heroes-aft) | 暗、前景遮擋 | `4f10193492958912742dca2cfe88c376e39152a105fcf9a64098b15fe92588bf`
[996681](https://www.dvidshub.net/video/996681/army-fitness-test-b-roll) | 無合用 MP4 或未完整取得 | —
[977033](https://www.dvidshub.net/video/977033/us-army-drill-sergeant-year-competition-army-fitness-test-b-roll-2) | 無合用 MP4 或未完整取得 | —
[998807](https://www.dvidshub.net/video/998807/army-fitness-test-b-roll-package) | 無合用 MP4 或未完整取得 | —
[1016826](https://www.dvidshub.net/video/1016826/b-roll-usareur-af-best-squad-competition-2026-day-1-army-fitness-test) | 無合用 MP4 或未完整取得 | —

另查 Pexels 12 頁及 Pixabay 6 頁，未取得可核實使用條件嘅片源。Mixkit 24308、11766、32308、24383、24277、24273 限個人用途，排除。未取得原檔無雜湊。37 個新原檔 SHA-256 互異，亦無撞上原 P5 19 個及早前 24 個原檔。人物、場景、動作另按畫面篩查。身份數為目測，無法排除跨片同人或未察覺嘅重剪。多人畫面及低光增加身份判讀難度。衣物、陰影、手錶及取樣頻率影響人工落點。單人重複動作及共用點選令事件相關。無第二位標註者覆核。結果限今批新片，不能當作跨場景達標證據。

### 補樣本本機驗算

`research/cache/219/p5/supplement` 內 `frozen` SHA-256 為 `c69f86e5fddd6b8b2e44c8880b3d0b90d0bc19f495d60cb15c8aaafbe5009b19`，`points` 為 `3218d93e80349a4b40a5be95c75cce5775ba8c4e294054c177682b34e45b47d0`。凍結內容包括判準、點選、逐幀參照、事件表、來源表及四段影片。原始網址另存 urls、urls2、urls3、pages、navyurl。研究檔案僅在本機。沿用 P5 Natural 及原模型，離線新偵測只跑新片 1,858 幀。重算用現有 trace。

~~~sh
p="$PWD/Tools/Bench"
cd research/cache/219/p5/supplement
shasum -a 256 -c frozen
python3 "$p/visibility219.py" score <trace | cmp - events.csv
python3 verify.py
python3 aggregate.py
~~~

另按逐幀記錄核算新增 337 幀 × 3 模式、33 組結果。P5 可見性及原評測測試各 5/5 通過。只更新報告，無改模型、追蹤器或評分程式。未做手機測試。

## P5 最後一輪補樣本

新增 1 人、2 次自然遮擋，兩次均缺髖。新增完整可評 0 人、0 次。累計目測 10 人、23 次，缺標 4 次。完整可評仍為 8 人、19 次，距目標差 2 人、11 次。三模式均低於 90%。舊 21 次只讀已驗結果。無改模型、追蹤器、門檻或重新點選。

批次 | 模式 | 全部確認成功 | 完整參照成功 | 完整失敗 | 缺標 | 錯選 | 未鎖 | 失鎖 | 難辨 | 成功延遲分布（幀 0/1/2/3） | 首清楚腕誤差中位數（有效數）
---|---|---|---|---|---|---|---|---|---|---|---
新增 | 自動 | 0/2 | 不可評 | 0 | 2 | 0 | 0 | 0 | 2 | — | —
新增 | 直接點選 | 0/2 | 不可評 | 0 | 2 | 0 | 2 | 0 | 2 | — | —
新增 | 預覽後點選 | 0/2 | 不可評 | 0 | 2 | 0 | 2 | 0 | 2 | — | —
合計 | 自動 | 14/23 | 14/19（73.68%） | 5 | 4 | 1 | 0 | 0 | 9 | 12/2/0/0 | 0.0709（17）
合計 | 直接點選 | 11/23 | 11/19（57.89%） | 8 | 4 | 0 | 6 | 0 | 9 | 9/2/0/0 | 0.0704（14）
合計 | 預覽後點選 | 11/23 | 11/19（57.89%） | 8 | 4 | 0 | 6 | 0 | 9 | 9/2/0/0 | 0.0704（14）

合計成功中位數 0 ms，最長 33.3 ms。新增兩次均無可核實嘅身份、腕誤差或恢復時間。錯選 0 只代表無法確認錯選。兩次共用 f10 (350,198)，兩種點選均 f11 拒絕。未鎖與難辨重疊。

### 篩選與凍結

- 增加抽幀頻率，查看上表公有領域快取 64 秒後段。764569 每 6 秒，其餘 854284、861489、663972、844670、974157、987547、906517、415755、796325、884919 每 2 秒。764569 約 275–281 秒遠腕全遮後切鏡，無同鏡清楚重現。663972 約 63–68 秒側面遠腕持續受遮。415755 有監考員遮擋。其餘所見多為平板支撐、其他動作、訪問或遠景。無法排除抽幀之間有漏檢。未重抓舊網址。
- 再搜尋防自殺掌上壓挑戰、空軍體測、陸軍放手掌上壓、海軍陸戰隊競賽。剔除舊網址、嵌入頁、同人及重剪。[32783](https://www.dvidshub.net/video/32783/cjtf-hoa-personnel-french-compete-slim-cat-challenge) 無可用 MP4 來源。[881951](https://www.dvidshub.net/video/881951/ita-gym-training-exercise-noble-jump-2023) 超過原 190 MB 上限。無重試。
- [DVIDS 805453](https://www.dvidshub.net/video/805453/wrair-soldiers-take-part-armys-new-combat-fitness-test) 標明 PUBLIC DOMAIN，沿用上文使用限制。原檔 SHA-256 `2af90bd428837e5faf1eb0795010ebbaa35d550fb43556cc2027759021ebcbd7`。核對舊雜湊及場景，未見重複。跨片同人無法完全排除。47 秒附近為平板支撐。只用 26–31 秒正面黑衫參加者，監考員遮住左腕手錶。畫面無另行翻轉，原片鏡像史未知。右肩可見，髖部被身體遮住。V2 在 f81 切鏡，窗末兩幀亦無參照。保留缺值。

事件 | 全遮幀 | 首 P 幀 / 原片約秒 | 首 C 幀 / 原片約秒 | 間隔幀 / ms
---|---|---|---|---
V1 | 15–20 | 21 / 26.700 | 22 / 26.733 | 1 / 33.3
V2 | 71–76 | 77 / 28.567 | 79 / 28.633 | 2 / 66.7

依原 P5 逐幀標註。只在 C 填腕心。推理前凍結於 `research/cache/219/p5/supplement/last`，points SHA-256 `e489bed8ccfa1d2b5fe12952c6d08ffc2a96a08b90a3051015bba960a68f88d1`。核對 frozen、模型及偵測程式。僅新片 150 幀推理，沿用 Natural --visibility 及原 100 ms 窗。核對 25 幀 × 3 模式均無唯一身份、定位或成功。快取內 sum.py 合併四批事件表。原評測及可見性測試各 5/5。已到最後一輪，停止補樣。
