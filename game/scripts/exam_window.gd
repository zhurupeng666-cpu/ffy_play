## 文件用途：提供设置考期、任命主副考、审批经费和核准放榜的政务窗口。
extends Window

const Exams = preload("res://scripts/imperial_exams.gd")
const PHASES: Dictionary = {"active":"筹备","review":"待核榜","posted":"已放榜","cancelled":"已撤销"}

var world: RefCounted
var terms: ItemList
var subject: OptionButton
var deadline_day: SpinBox
var test_day: SpinBox
var quota: SpinBox
var chief: OptionButton
var deputy: OptionButton
var appropriation: SpinBox
var moved_day: SpinBox
var report: RichTextLabel
var feedback: Label
var preparations: VBoxContainer
var post_button: Button
var check_button: Button
var updating: int = -1


# 窗口控件：上方发榜，下方左侧切换考期，右侧处理人事、预算与公榜。
func _ready() -> void:
	title="科举武举"
	transient=true
	exclusive=true
	close_requested.connect(hide)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left","right","top","bottom"]:
		margin.add_theme_constant_override("margin_"+side,12)
	add_child(margin)
	var column := VBoxContainer.new()
	margin.add_child(column)
	var launch := HBoxContainer.new()
	column.add_child(launch)
	subject=OptionButton.new()
	launch.add_child(subject)
	for label: String in Exams.TITLES:
		subject.add_item(label)
	deadline_day=_spin(launch,"报名截止",1,120000000)
	test_day=_spin(launch,"开考日",1,120000000)
	quota=_spin(launch,"录取名额",1,30)
	quota.value=8
	_button(launch,"发榜",_publish)
	_button(launch,"人才名册",_show_talent)
	var body := HSplitContainer.new()
	body.size_flags_vertical=Control.SIZE_EXPAND_FILL
	column.add_child(body)
	terms=ItemList.new()
	terms.custom_minimum_size.x=205
	body.add_child(terms)
	terms.item_selected.connect(_show)
	var details := VBoxContainer.new()
	body.add_child(details)
	report=RichTextLabel.new()
	report.size_flags_vertical=Control.SIZE_EXPAND_FILL
	details.add_child(report)
	preparations=VBoxContainer.new()
	details.add_child(preparations)
	var personnel := HBoxContainer.new()
	preparations.add_child(personnel)
	chief=OptionButton.new()
	deputy=OptionButton.new()
	personnel.add_child(chief)
	personnel.add_child(deputy)
	_button(personnel,"任命",func()->void: _act("appoint"))
	var budget := HBoxContainer.new()
	preparations.add_child(budget)
	appropriation=_spin(budget,"批款金额",0,1000)
	_button(budget,"批准拨款",func()->void: _act("budget"))
	var timing := HBoxContainer.new()
	preparations.add_child(timing)
	moved_day=_spin(timing,"新开考日",1,120000000)
	_button(timing,"确认改期",func()->void: _act("change"))
	_button(timing,"撤销考期",_ask_cancel)
	var verdict := HBoxContainer.new()
	details.add_child(verdict)
	post_button=_button(verdict,"核准放榜",func()->void: _act("post"))
	check_button=_button(verdict,"退回复核",func()->void: _act("recheck"))
	feedback=Label.new()
	feedback.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	column.add_child(feedback)


# 数字控件：用标签标记日期和金额，限制为有效整数。
func _spin(row: HBoxContainer,caption: String,lower: int,upper: int) -> SpinBox:
	var label := Label.new()
	label.text=caption
	row.add_child(label)
	var spin := SpinBox.new()
	spin.min_value=lower
	spin.max_value=upper
	spin.custom_minimum_size.x=80
	row.add_child(spin)
	return spin


# 操作控件：连接正式命令，业务校验留在考试服务。
func _button(row: HBoxContainer,caption: String,action: Callable) -> Button:
	var button := Button.new()
	button.text=caption
	row.add_child(button)
	button.pressed.connect(action)
	return button


# 展示入口：按当前游戏日填入默认日程，优先查看最近考期。
func open(state: RefCounted) -> void:
	world=state
	deadline_day.value=world.current_day()+Exams.OPEN_DAYS
	test_day.value=deadline_day.value+Exams.PREP_DAYS
	feedback.text=""
	_refresh_list(world.exams.size()-1)
	popup_centered(Vector2i(830,530))


# 日结刷新：只有游戏日变化时自动同步，不覆盖玩家正在填写的发榜日期。
func _process(_delta: float) -> void:
	if visible and world!=null and updating!=world.current_day():
		_refresh_list(_selected())


# 列表模块：按创建顺序稳定识别当前考期。
func _refresh_list(choice: int) -> void:
	updating=world.current_day()
	terms.clear()
	for exam: Dictionary in world.exams:
		terms.add_item("%s ｜第 %d 日 · %s" % [Exams.TITLES[exam["kind"]],exam["date"],PHASES[exam["phase"]] if exam["alert"].is_empty() else "待处置"])
	if world.exams.is_empty():
		report.text="暂无考期。先选科目与级别，再填写日期发榜。"
		preparations.hide()
		post_button.hide()
		check_button.hide()
	else:
		var index: int = clampi(choice,0,world.exams.size()-1)
		terms.select(index)
		_show(index)


# 当前考期详情：显示报名、预算、主考和公榜状态，显示最终录取资格。
func _show(index: int) -> void:
	var exam: Dictionary = world.exams[index]
	var quote: int = Exams.budget(exam,maxi(exam["registered"].size(),exam["seats"]))
	var lines: PackedStringArray = [
		"%s · %s" % [Exams.TITLES[exam["kind"]],PHASES[exam["phase"]]],
		"第 %d 日截止报名 · 第 %d 日开考 · 名额 %d" % [exam["deadline"],exam["date"],exam["seats"]],
		"报名 %d 人 · 预算申请 %d 金 · 已预留 %d 金 · 实支 %d 金" % [exam["registered"].size(),quote,exam["reserved"],exam["spent"]]]
	if exam["chief"]>0:
		lines.append("主考 "+world.Academy.teacher_name(world,exam["chief"]))
	if exam["deputy"]>0:
		lines.append("副考 "+world.Academy.teacher_name(world,exam["deputy"]))
	if not exam["alert"].is_empty():
		lines.append("待处置 · "+exam["alert"])
	if exam["phase"] in ["review","posted"]:
		lines.append("")
		for i: int in range(exam["results"].size()):
			var row: Dictionary = exam["results"][i]
			lines.append("%d. %s · %d 分 · %s" % [i+1,row["name"],row["mark"],"录取" if row["admitted"] else "落榜"])
	report.text="\n".join(lines)
	preparations.visible=exam["phase"]=="active"
	post_button.visible=exam["phase"]=="review"
	check_button.visible=post_button.visible
	if not preparations.visible:
		return
	chief.clear()
	deputy.clear()
	chief.add_item("选择主考",0)
	deputy.add_item("无副考",0)
	for uid: int in Exams.officials(world,exam):
		var name: String = world.Academy.teacher_name(world,uid)
		chief.add_item(name,uid)
		deputy.add_item(name,uid)
		if uid==exam["chief"]:
			chief.select(chief.item_count-1)
		if uid==exam["deputy"]:
			deputy.select(deputy.item_count-1)
	appropriation.value=quote
	moved_day.value=maxi(world.current_day()+2,exam["date"])


# 人才名册：从正式榜单汇总仍在籍的文武后备与高级教习人选。
func _show_talent() -> void:
	terms.deselect_all()
	preparations.hide()
	post_button.hide()
	check_button.hide()
	var lines: PackedStringArray = ["人才名册"]
	var pool: Dictionary = Exams.adults(world)
	for discipline: int in [0,1]:
		lines.append("")
		lines.append("科举" if discipline==0 else "武举")
		var count: int = 0
		for uid: int in pool:
			var rank: int = Exams.grade(world,uid,discipline)
			if rank>=2:
				lines.append("%s · %s" % [pool[uid]["member"]["name"],"高级人才 · 可列教习候选" if rank==3 else "后备人才 · 可报高级考试"])
				count+=1
		if count==0:
			lines.append("暂无二级及以上录取者")
	report.text="\n".join(lines)


# 选中索引：未选择任何考期时返回负值，避免误操作。
func _selected() -> int:
	var selected: PackedInt32Array = terms.get_selected_items()
	return -1 if selected.is_empty() else selected[0]


# 发榜入口：成功后定位新考期并显示结果。
func _publish() -> void:
	var error: String = Exams.publish(world,subject.selected,int(deadline_day.value),int(test_day.value),int(quota.value))
	feedback.text="考期已发布，居民可报名。" if error.is_empty() else error
	if error.is_empty():
		_refresh_list(world.exams.size()-1)


# 变更入口：始终对所选考期进行操作，拒绝陈旧状态后保留错误信息。
func _act(action: String) -> void:
	var index: int = _selected()
	if index<0:
		return
	var exam: Dictionary = world.exams[index]
	var reason: String = ""
	match action:
		"appoint":
			reason=Exams.appoint(world,exam,chief.get_selected_id(),deputy.get_selected_id())
		"budget":
			reason=Exams.approve_budget(world,exam,int(appropriation.value))
		"change":
			reason=Exams.change(world,exam,int(moved_day.value))
		"cancel":
			reason=Exams.cancel(world,exam)
		"post":
			reason=Exams.post(world,exam)
		"recheck":
			reason=Exams.recheck(world,exam)
	feedback.text="已办理，相关结果已记入奏章。" if reason.is_empty() else reason
	if reason.is_empty():
		_refresh_list(index)


# 撤销确认：退库并关闭考期前要求玩家二次确认。
func _ask_cancel() -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title="撤销考期"
	dialog.transient=true
	dialog.exclusive=true
	dialog.dialog_text="撤销本期考试并退回预留经费？"
	add_child(dialog)
	dialog.confirmed.connect(func()->void:
		_act("cancel")
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()
