# 掌上壓 Demo

量度左右兩側肩、肘、腕三點形成嘅夾角，顯示全段幅度同時間曲線。

喺 repo 根目錄執行。第一行用已有影片，第二行示範指定影片同時段，二揀一。

```sh
Examples/PushUp/run
Examples/PushUp/run "/path/to/video.mp4" --start 1 --seconds 5
```

預設讀取 `research/cache/normalized/pushup-kettlebell-crush-grip.mp4`。原片無隨 repo 提交。
用瀏覽器開啟最後一行顯示嘅 SVG。[環境要求及讀圖方法](../README.md)

## 結果預覽

本機實片經 TrackerEval 推算，只保留骨架同數據。壺鈴掌上壓共 257 幀。此 Demo 只報右肘，左側固定顯示未知。通用網頁會分開計算左右兩側。

右肘有效 116 幀，範圍 85°–165°，幅度 80°。第 96 幀（由 0 起計，3.200 秒）右肘點落喺壺鈴，肩腕投影近乎重合。原始點保留，角度顯示未知。其餘讀數仍可能受遮擋或定位偏差影響。

![掌上壓骨架及角度曲線](preview.svg)
