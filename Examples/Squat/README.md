# 深蹲 Demo

量度左右兩側髖、膝、踝三點形成嘅夾角，顯示全段幅度同時間曲線。

喺 repo 根目錄執行。第一行用已有影片，第二行示範指定影片同時段，二揀一。

```sh
Examples/Squat/run
Examples/Squat/run "/path/to/video.mp4" --start 1 --seconds 5
```

預設讀取 `research/cache/normalized/squat-barbell-back.mp4`。原片無隨 repo 提交。
用瀏覽器開啟最後一行顯示嘅 SVG。[環境要求及讀圖方法](../README.md)

## 結果預覽

本機實片經 TrackerEval 推算，只保留骨架同數據。槓鈴背蹲共 213 幀。左膝有效 179 幀。右膝無有效角度，幅度未知。

![深蹲骨架及角度曲線](preview.svg)
