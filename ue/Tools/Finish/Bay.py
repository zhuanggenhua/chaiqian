from PIL import Image,ImageFont,ImageDraw
sheet=Image.new('RGBA',(2048,1024))
pen=ImageDraw.Draw(sheet)
font=ImageFont.truetype('C:/Windows/Fonts/msyhbd.ttc',48)
terms='机体装配 右臂 左臂 肩架 头部 核心 腿部 脉冲光束炮 联装火箭筒 螺旋钻头 复合臂盾 攻城复合炮 蜂巢发射巢 磁轨长炮 巡空雷达 双目观瞄器 重型反应堆 中型动力舱 轻型动力舱 重装支撑腿 疾行推进腿 铁隼 潮汐 掠影 出击 超过负重 供电不足 需要直射武器 装甲 负重 功耗 移动 切换预设 旋转 选择 更换 结束回合 掘进 破土 冲撞 展开 发射 横扫 弹群 锁定 确认 取消 地下 能量 近战 战斗胜利 机体失效 返回机库 切换视角'.split()
for i,s in enumerate(terms):
 pen.text((i%4*512+3,i//4*72+33),s,font=font,fill='white',anchor='lm')
sheet.save('SourceArt/Finish/HUD/T_Bay.png')
