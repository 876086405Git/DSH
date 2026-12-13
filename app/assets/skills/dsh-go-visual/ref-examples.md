# 示例卡片

每张都经过 App 的解析器校验（没有任何问题提示），可以照着改。真实回复里，卡片前面先用一两句话给出结论；数字换成用户的真实数据，估算写进 `caption`。

## 1. 学习 · 斜抛演示（交互卡 + plot）

滑块改角度和速度，轨迹、落点和两个数字当场跟着变；曲线只画到落点（曲线自己的 `x` 定义域）。

```dsh-ui
{"v":2,"type":"stack","title":"斜抛：同样的速度，45° 飞得最远","data":{"speed":12,"deg":45},"calc":{"rad":"deg*pi/180","R":"speed^2*sin(2*rad)/9.8","H":"(speed*sin(rad))^2/19.6"},"children":[{"type":"row","children":[{"type":"metric","label":"射程","value":{"=":"R","suffix":" m","digits":1}},{"type":"metric","label":"最高","value":{"=":"H","suffix":" m","digits":1}}]},{"type":"plot","x":[0,24],"y":[0,12],"fn":[{"fn":"x*tan(rad)-9.8*x^2/(2*speed^2*cos(rad)^2)","name":"轨迹","x":[0,{"=":"R"}]}],"marks":[{"x":{"=":"R/2"},"y":{"=":"H"},"label":"最高点"},{"x":{"=":"R"},"y":0,"label":"落点"}],"xLabel":"距离 m","yLabel":"高度 m","caption":"忽略空气阻力，g 取 9.8"},{"type":"slider","label":"角度","bind":"deg","min":15,"max":75,"step":5,"unit":"°"},{"type":"slider","label":"初速度","bind":"speed","min":5,"max":15,"step":1,"unit":"m/s"}]}
```

## 2. 学习 · 小测（quiz）

题目在手机上当场判对错，不花 token；多个正确答案时 `answer` 写数组。

```dsh-ui
{"v":2,"type":"stack","title":"氧化还原 · 小测","children":[{"type":"quiz","question":"下列反应中，属于氧化还原反应的是？","options":["CaCO₃ 高温分解","Zn + H₂SO₄ → ZnSO₄ + H₂↑","NaOH + HCl → NaCl + H₂O","CO₂ + H₂O → H₂CO₃"],"answer":1,"explain":"锌从 0 价升到 +2 价，氢从 +1 价降到 0 价：有化合价变化。"},{"type":"quiz","question":"下列物质在反应中常作**氧化剂**的是？（多选）","options":["O₂","KMnO₄","H₂","浓 H₂SO₄"],"answer":[0,1,3],"explain":"H₂ 通常作还原剂。"}]}
```

## 3. 学习 · 打卡热力图（静态卡）

标题就是结论；两三个数字在前，热力图在后。

```dsh-ui
{"type":"stack","title":"近 6 周学了 22 小时，周末偏少","children":[{"type":"row","children":[{"type":"metric","label":"工作日日均","value":"35 分钟"},{"type":"metric","label":"周末日均","value":"22 分钟","tone":"warn"}]},{"type":"chart","kind":"heatmap","x":["第1周","第2周","第3周","第4周","第5周","第6周"],"y":["一","二","三","四","五","六","日"],"values":[[30,45,40,50,35,60],[20,0,35,40,30,45],[40,50,45,30,50,40],[0,30,20,45,40,35],[25,40,60,30,0,50],[0,0,90,0,60,0],[60,0,30,0,0,20]],"unit":"分钟"}]}
```

## 4. 理财 · 房贷计算器（交互卡）

公式写在 `calc` 里按顺序算；环形图的数值也是公式，跟着滑块变。估算口径写在 `caption`。

```dsh-ui
{"v":2,"type":"stack","title":"房贷月供","data":{"loan":100,"rate":3.1,"years":"30"},"calc":{"r":"rate/1200","n":"years*12","k":"(1+r)^n","pay":"loan*10000*r*k/(k-1)","interest":"pay*n-loan*10000"},"children":[{"type":"row","children":[{"type":"metric","label":"月供","value":{"=":"pay","prefix":"¥","digits":0},"caption":"等额本息，估算"},{"type":"metric","label":"总利息","value":{"=":"interest","prefix":"¥","digits":0}}]},{"type":"chart","kind":"donut","categories":["本金","利息"],"series":[{"values":[{"=":"loan*10000"},{"=":"interest"}]}],"unit":"元"},{"type":"slider","label":"贷款","bind":"loan","min":10,"max":300,"step":10,"unit":"万"},{"type":"slider","label":"年利率","bind":"rate","min":2.5,"max":5,"step":0.05,"unit":"%"},{"type":"segmented","label":"年限","bind":"years","options":[{"label":"10 年","value":"10"},{"label":"20 年","value":"20"},{"label":"30 年","value":"30"}]}]}
```

## 5. 理财 · 月度支出（静态卡）

环形图只放一组、各块加起来是整体；只有一个值得提醒的点，用一个 `callout`。

```dsh-ui
{"type":"stack","title":"11 月支出 ¥6,240","children":[{"type":"chart","kind":"donut","categories":["房租","餐饮","交通","购物","其他"],"series":[{"values":[2800,1650,420,870,500]}],"unit":"元","caption":"来自你导出的账单，已去掉转账"},{"type":"callout","tone":"warn","text":"餐饮比 10 月多 ¥460，主要是外卖。"}]}
```

## 6. 健身 · 间歇训练（timer + checklist）

计时器和清单都只在手机上动，不会发消息给你。

```dsh-ui
{"v":2,"type":"stack","title":"HIIT：4 个动作 × 4 轮","children":[{"type":"text","text":"每个动作 40 秒、休息 20 秒，做完一个勾一个。"},{"type":"timer","label":"一组 40 秒","seconds":40},{"type":"checklist","label":"动作","items":["开合跳",{"label":"深蹲","detail":"膝盖对准脚尖方向"},"俯卧撑","登山跑"]}]}
```

## 7. 健身 · 体测对比（radar）

几个维度同一分制，两次对比；标题点出变化最大的那一项。

```dsh-ui
{"type":"stack","title":"三个月体测：核心进步最大","children":[{"type":"chart","kind":"radar","categories":["耐力","力量","柔韧","速度","核心"],"series":[{"name":"9月","values":[62,55,40,58,50]},{"name":"12月","values":[74,63,46,60,68]}],"max":100,"caption":"体测分数换算成百分制"}]}
```

## 8. 出行 · 方案对比后让用户选（compare + options）

标题先给推荐；`options` 放最后，写完这张卡就结束这一轮。

```dsh-ui
{"type":"stack","title":"上海 → 杭州：高铁最省心","children":[{"type":"compare","items":[{"title":"高铁","badge":"推荐","rows":[["门到门","约 1.5 小时"],["单程","约 ¥73"],["准点","高"]]},{"title":"自驾","rows":[["门到门","2–3 小时"],["单程","约 ¥250（油费+过路费）"],["准点","看路况"]]},{"title":"大巴","rows":[["门到门","约 3 小时"],["单程","约 ¥68"],["准点","一般"]]}]},{"type":"options","id":"trip","options":[{"label":"高铁","description":"帮我看明早的车次"},{"label":"自驾","description":"规划路线和停车"},{"label":"再比较一下"}],"freetext":"有别的想法"}]}
```

## 9. 工作汇报 · 季度经营（metric + 柱线组合）

一行三个数字带出结论，营收是柱、毛利率是右轴的线。

```dsh-ui
{"type":"stack","title":"Q3 营收 ¥1,280 万，环比 +12%","children":[{"type":"row","children":[{"type":"metric","label":"营收","value":"¥1,280 万","tone":"good","caption":"环比 +12%"},{"type":"metric","label":"毛利率","value":"41.5%","caption":"环比 −1.2 pt"},{"type":"metric","label":"新客","value":"3,420"}]},{"type":"chart","kind":"bar","categories":["7月","8月","9月"],"series":[{"name":"营收","values":[392,418,470]},{"name":"毛利率","kind":"line","axis":"right","values":[42.3,41.8,40.6]}],"unit":"万元","unitRight":"%","caption":"9 月数据截至 9 月 28 日"}]}
```

## 10. 生活工具 · 聚餐登记（form）

根节点直接是 `form`；用户点提交才发回「提交：日期=…；时段=…」。表单放在回复最后。

```dsh-ui
{"v":2,"type":"form","title":"团建聚餐：定时间和口味","submitLabel":"交给我安排","data":{"people":8,"slot":"晚饭"},"children":[{"type":"date","label":"日期","bind":"day","required":true},{"type":"segmented","label":"时段","bind":"slot","options":["午饭","晚饭"]},{"type":"stepper","label":"人数","bind":"people","min":2,"max":30},{"type":"chips","label":"口味","bind":"taste","multi":true,"options":["川菜","粤菜","日料","火锅","西餐"]},{"type":"textField","label":"忌口","bind":"avoid","placeholder":"没有可以不填"}]}
```
