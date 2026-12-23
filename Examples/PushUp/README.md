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

本機實片經 TrackerEval 推算，只保留骨架同數據。壺鈴掌上壓共 257 幀。遠側（左）臂全程被軀幹遮擋，肘部貼近身體中線、幅度被低估，匯報標為未知；近側（右）臂有效 117 幀，3° – 165°。右肘最低 3° 可能係壺鈴誤定位嘅崩潰幀。

![掌上壓骨架及角度曲線](preview.svg)
