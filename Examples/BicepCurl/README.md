# 彎舉 Demo

量度左右兩側肩、肘、腕三點形成嘅夾角，顯示全段幅度同時間曲線。

喺 repo 根目錄執行。第一行用已有影片，第二行示範指定影片同時段，二揀一。

```sh
Examples/BicepCurl/run
Examples/BicepCurl/run "/path/to/video.mp4" --start 1 --seconds 5
```

預設讀取 `research/cache/clips/bicep-curl-cdc-excerpt-36s-46s.mp4`。原片無隨 repo 提交。
用瀏覽器開啟最後一行顯示嘅 SVG。[環境要求及讀圖方法](../README.md)

## 結果預覽

本機實片經 TrackerEval 推算，只保留骨架同數據。啞鈴彎舉共 300 幀。左肘有效 67 幀，右肘 70 幀。曲線有較長空白，幅度受少量極端讀數影響。

![彎舉骨架及角度曲線](preview.svg)
