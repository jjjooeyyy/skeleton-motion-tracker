# 深蹲 Demo

量度左右兩側髖、膝、踝三點形成嘅夾角，顯示全段幅度同時間曲線。

喺 repo 根目錄執行。第一行用已有影片，第二行示範指定影片同時段，二揀一。

```sh
Examples/Squat/run
Examples/Squat/run "/path/to/video.mp4" --start 1 --seconds 5
```

預設讀取 `research/cache/normalized/overhead-kb-squat.mp4`。原片無隨 repo 提交。
用瀏覽器開啟最後一行顯示嘅 SVG。[環境要求及讀圖方法](../README.md)

## 結果預覽

本機實片經 TrackerEval 推算，只保留骨架同數據。站立過頂壺鈴深蹲共 375 幀；右踝全程清晰（372/375 幀置信 ≥ 0.30，0 低置信、3 缺失），右膝 372 幀有效，幅度 72°–180°（蹲底 72° → 站立 180°），左膝 371 幀有效，全程 0 身份切換、單鎖保持。

原先嘅 `squat-barbell-back` 因右踝出框／遮擋，右膝 0 有效讀數、幅度未知；屬偵測覆蓋不足而非計算 bug，影片仍於 `research/cache/normalized/` 保留作對照。

![深蹲骨架及角度曲線](preview.svg)
