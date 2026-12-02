## 文件用途：办理六类文武分级考试的发榜、预算、考试、复核和正式录取。
extends RefCounted

const TITLES: Array[String] = ["县试","乡试","会试","武县试","武乡试","武会试"]
const CUTS: Array[int] = [22,30,38]
const OPEN_DAYS: int = 5
const PREP_DAYS: int = 2
const MAX_ORDERS: int = 120


# 考期档案：编号由追加顺序确定，已经放榜的考期提供逐级资格。
static func initial() -> Array[Dictionary]:
	return []


# 个人索引：从在籍成年人取得户号、姓名和档案，用于报名及回避。
static func adults(world: RefCounted) -> Dictionary:
	var result: Dictionary = {}
	for household: int in range(world.resident_register.size()):
		for person: Dictionary in world.resident_register[household]["people"]:
			var age: int = world.Register.age(person,world.current_day())
			if age>=18 and age<65:
				result[person["profile"]["id"]]={"owner":household,"member":person}
	return result


# 等级资格：只认可已核准公榜，历史自动考试资格继续供原有任用使用。
static func grade(world: RefCounted,uid: int,discipline: int) -> int:
	var highest: int = 0
	for exam: Dictionary in world.exams:
		if exam["phase"]!="posted" or int(exam["kind"])/3!=discipline:
			continue
		for row: Dictionary in exam["results"]:
			if row["uid"]==uid and row["admitted"]:
				highest=maxi(highest,int(exam["kind"])%3+1)
	return highest


# 排期：每一科每一级同日只办一场，报名和筹备各有最短期限。
static func publish(world: RefCounted,kind: int,deadline: int,date: int,seats: int) -> String:
	if not world.capital_layout or kind<0 or kind>=TITLES.size() or seats<1 or seats>30 or world.exams.size()>=MAX_ORDERS:
		return "考试类别、名额或考期数量无效"
	if deadline<world.current_day()+OPEN_DAYS or date<deadline+PREP_DAYS or date>world.current_day()+90:
		return "报名至少留五日，报名截止后至少留两日筹备，开考须在九十日内"
	if world.exams.any(func(e:Dictionary)->bool: return e["kind"]==kind and e["date"]==date and e["phase"]!="cancelled"):
		return "同级同科当日已有考期"
	world.exams.append({"kind":kind,"deadline":deadline,"date":date,"seats":seats,"chief":0,"deputy":0,"reserved":0,"spent":0,"phase":"active","registered":[],"results":[],"alert":""})
	world.post_report("科举武举","考试发榜","%s于第 %d 日开考，报名第 %d 日截止，录取名额 %d。" % [TITLES[kind],date,deadline,seats])
	return ""


# 任命候选：高级任用沿用原有资格；基层主考也可由本地技能达标的成年人担当。
static func officials(world: RefCounted,exam: Dictionary) -> Array[int]:
	var result: Array[int] = []
	var kind: int = exam["kind"]
	var discipline: int = world.Academy.CIVIL if kind<3 else world.Academy.MARTIAL
	var pool: Dictionary = adults(world)
	for uid: int in pool:
		var candidate: Dictionary = pool[uid]
		var profile: Dictionary = candidate["member"]["profile"]
		var office: bool = world.household_economy.get("civil" if kind<3 else "general",-1)==candidate["owner"]
		if office or world.Academy.score(world,uid,discipline)>=world.Academy.TEACHER_PASS or grade(world,uid,kind/3)>=maxi(1,kind%3) or (kind%3==0 and profile["skills"][discipline]>=180):
			result.append(uid)
	return result


# 人事审批：正副考官不得同户，候选人当前必须在籍且资格仍有效。
static func appoint(world: RefCounted,exam: Dictionary,chief: int,deputy: int) -> String:
	if exam["phase"]!="active":
		return "本场考试已结束筹备"
	var candidates: Array[int] = officials(world,exam)
	var pool: Dictionary = adults(world)
	if not candidates.has(chief) or (deputy>0 and (not candidates.has(deputy) or pool[chief]["owner"]==pool[deputy]["owner"])):
		return "请选择合资格主考，副考须与主考分属不同家庭"
	exam["chief"]=chief
	exam["deputy"]=deputy
	exam["alert"]=""
	world.post_report("科举武举","考官就任","%s由%s主考%s。" % [TITLES[exam["kind"]],pool[chief]["member"]["name"],"、%s副考" % pool[deputy]["member"]["name"] if deputy>0 else ""])
	return ""


# 经费报价：固定考场与人员费加按人开销，武科另列器材医护。
static func budget(exam: Dictionary,count: int) -> int:
	return 40+int(exam["kind"])%3*18+(15 if exam["kind"]>=3 else 0)+count*(2+int(exam["kind"])%3)


# 预算审批：先从国库预留，期满按实考人数花用，差额在结案时退回。
static func approve_budget(world: RefCounted,exam: Dictionary,amount: int) -> String:
	if exam["phase"]!="active" or exam["chief"]<=0:
		return "请先任命主考"
	var requested: int = budget(exam,maxi(exam["seats"],exam["registered"].size()))
	if amount<0 or amount>requested or amount-exam["reserved"]>world.resources["gold"] or world.resources["gold"]+exam["reserved"]-amount>1000000000:
		return "批款金额超出申请或国库可用余额"
	world.resources["gold"]+=int(exam["reserved"])-amount
	exam["reserved"]=amount
	exam["alert"]=""
	world.post_report("科举武举","考试经费批复","%s已预留 %d 金，主考申报 %d 金。" % [TITLES[exam["kind"]],amount,requested])
	return ""


# 改期保持原报名册，取消则一次退回预留经费。
static func change(world: RefCounted,exam: Dictionary,date: int) -> String:
	if exam["phase"]!="active" or date<world.current_day()+PREP_DAYS or date>world.current_day()+90 or date<exam["deadline"]+PREP_DAYS:
		return "新开考日须留出两日筹备且在九十日内"
	if world.exams.any(func(other:Dictionary)->bool: return other!=exam and other["kind"]==exam["kind"] and other["date"]==date and other["phase"]!="cancelled"):
		return "同级同科新日期已有考期"
	for other: Dictionary in world.exams:
		if other==exam or other["phase"]!="active" or other["date"]!=date:
			continue
		for uid: int in exam["registered"]:
			if other["registered"].has(uid):
				return "新日期与已报名考生的其他考期冲突"
	exam["date"]=date
	exam["alert"]=""
	world.post_report("科举武举","考试改期","%s改至第 %d 日开考，已有报名保留。" % [TITLES[exam["kind"]],date])
	return ""


# 撤销筹备中的考期并退库，已经开考的成绩可继续复核与放榜。
static func cancel(world: RefCounted,exam: Dictionary) -> String:
	if exam["phase"]!="active" or world.resources["gold"]>1000000000-int(exam["reserved"]):
		return "当前考期无法撤销或国库无法收回预算"
	world.resources["gold"]+=exam["reserved"]
	exam["reserved"]=0
	exam["phase"]="cancelled"
	exam["alert"]=""
	world.post_report("科举武举","考试撤销","%s考期已撤销，预留经费退库。" % TITLES[exam["kind"]])
	return ""


# 报名和筹备日结：同一天仅报一场，优先参加已取得资格的较高级别。
static func settle(world: RefCounted,day: int) -> void:
	if world.exams.is_empty():
		return
	var pool: Dictionary = adults(world)
	var active: Array = []
	for exam: Dictionary in world.exams:
		if exam["phase"]=="active":
			active.append(exam)
	active.sort_custom(func(a:Dictionary,b:Dictionary)->bool: return a["kind"]%3>b["kind"]%3 if a["kind"]%3!=b["kind"]%3 else a["date"]<b["date"])
	var occupied: Dictionary = {}
	for exam: Dictionary in active:
		for uid: int in exam["registered"]:
			occupied["%d:%d" % [exam["date"],uid]]=true
	for exam: Dictionary in active:
		if day<=exam["deadline"]:
			var kind: int = exam["kind"]
			for uid: int in pool:
				if exam["registered"].size()>=120:
					break
				var key: String = "%d:%d" % [exam["date"],uid]
				if occupied.has(key) or grade(world,uid,kind/3)!=kind%3:
					continue
				if _prefers_other(world,active,exam,uid,pool[uid]["member"]["profile"],day):
					continue
				exam["registered"].append(uid)
				occupied[key]=true
		if day==exam["deadline"]+1:
			world.post_report("科举武举","报名截止与经费申报","%s实报 %d 人，申请 %d 金。" % [TITLES[exam["kind"]],exam["registered"].size(),budget(exam,exam["registered"].size())])
		if day>=exam["date"]:
			_sit(world,exam,pool,day)


# 同期分流：文武同日时，具备两边资格者按个人擅长的科目报名。
static func _prefers_other(world: RefCounted,active: Array,exam: Dictionary,uid: int,profile: Dictionary,day: int) -> bool:
	var kind: int = exam["kind"]
	var skill: Array = profile["skills"]
	var potential: Array = profile["potential"]
	var civil: int = skill[1]+potential[1]*2
	var martial: int = skill[0]+potential[0]*2
	var discipline: int = kind/3
	var preferred: int = 1 if martial>civil or (martial==civil and uid%2==0) else 0
	if preferred==discipline:
		return false
	for other: Dictionary in active:
		var target: int = other["kind"]
		if target/3==preferred and other["date"]==exam["date"] and day<=other["deadline"] and other["registered"].size()<120 and grade(world,uid,preferred)==target%3:
			return true
	return false


# 开考闸门：复核在籍主考、回避人手与预算；待处置考期只在核准改期后重新开考。
static func _sit(world: RefCounted,exam: Dictionary,pool: Dictionary,day: int) -> void:
	if day>exam["date"]:
		return
	var chief: int = exam["chief"]
	var deputy: int = exam["deputy"]
	var candidates: Array[int] = officials(world,exam)
	var reason: String = ""
	var attendance: Array[int] = []
	if not candidates.has(chief):
		reason="主考缺位"
	else:
		for uid: int in exam["registered"]:
			if not pool.has(uid) or uid in [chief,deputy]:
				continue
			var owner: int = pool[uid]["owner"]
			var school: String = world.education["students"].get(str(uid),{}).get("school","")
			var tutor: int = world.academy["teachers"].get(school,0)
			var conflict: bool = owner==pool[chief]["owner"] or tutor==chief
			if conflict and (not candidates.has(deputy) or pool[deputy]["owner"]==owner or tutor==deputy):
				reason="有同户或直属师生考生须由独立副考复核"
			attendance.append(uid)
	var actual: int = budget(exam,attendance.size())
	var wood: int = ceili(attendance.size()/6.0)*int(exam["kind"]>=3)
	var supplies: int = ceili(attendance.size()/8.0)
	if reason.is_empty() and exam["reserved"]<actual:
		reason="已批经费不足 %d 金" % (actual-int(exam["reserved"]))
	if reason.is_empty() and (world.resources["wood"]<wood or world.resources["food"]<supplies):
		reason="考场耗材或考务用粮未备齐"
	if not reason.is_empty():
		exam["alert"]=reason
		world.post_report("科举武举","考试待处置",TITLES[exam["kind"]]+" · "+reason+"，请补办并改期。")
		return
	world.resources["wood"]-=wood
	world.resources["food"]-=supplies
	var marks: Array = []
	for uid: int in attendance:
		marks.append(_mark(world,exam,pool[uid]["member"],day))
	_rank(exam,marks)
	exam["results"]=marks
	exam["spent"]=actual
	exam["phase"]="review"
	exam["alert"]=""
	world.post_report("科举武举","拟录取榜待核","%s实考 %d 人，缺考 %d 人，拟录取待领主核准。" % [TITLES[exam["kind"]],attendance.size(),exam["registered"].size()-attendance.size()])


# 排名模块：按总分、主项、个人编号排序，套用本级合格线和名额。
static func _rank(exam: Dictionary,marks: Array) -> void:
	marks.sort_custom(func(a:Dictionary,b:Dictionary)->bool:
		if a["mark"]!=b["mark"]:
			return a["mark"]>b["mark"]
		if a["main"]!=b["main"]:
			return a["main"]>b["main"]
		return a["uid"]<b["uid"])
	for index: int in range(marks.size()):
		marks[index]["admitted"]=index<exam["seats"] and marks[index]["mark"]>=CUTS[int(exam["kind"])%3]


# 复核入口：按原试卷锁定分复算排名，不因读档或后来技能变化重算当日试卷。
static func recheck(world: RefCounted,exam: Dictionary) -> String:
	if exam["phase"]!="review":
		return "只有待核准的榜单可以复核"
	_rank(exam,exam["results"])
	world.post_report("科举武举","考试榜单复核",TITLES[exam["kind"]]+"已按原试卷核对分数、排序和名额，待核准公榜。")
	return ""


# 考卷评分：文科按策论财赋律例，武科按训练统御后勤，随机幅度固定在正负五分。
static func _mark(world: RefCounted,exam: Dictionary,member: Dictionary,day: int) -> Dictionary:
	var profile: Dictionary = member["profile"]
	var skills: Array = profile["skills"]
	var military: bool = exam["kind"]>=3
	var main: int = roundi(float(skills[6] if military else skills[1])/10.0)
	var value: float = skills[0]*0.035+skills[6]*0.04+skills[3]*0.025 if military else skills[1]*0.045+skills[2]*0.035+skills[6]*0.02
	var seed: int = world.household_economy.get("seed",61403)
	var roll: int = posmod(hash(Vector3i(seed+exam["kind"]*251,day,profile["id"])),11)-5
	return {"uid":profile["id"],"name":member["name"],"mark":clampi(roundi(value)+roll,0,100),"main":main,"admitted":false}


# 放榜事务：入围者解锁下一等级，高级录取进入教习名册，余额原子退回。
static func post(world: RefCounted,exam: Dictionary) -> String:
	if exam["phase"]!="review":
		return "本场考试尚无可公布成绩"
	var refund: int = int(exam["reserved"])-int(exam["spent"])
	if world.resources["gold"]>1000000000-refund:
		return "国库暂无法接收结余"
	exam["phase"]="posted"
	exam["reserved"]=0
	world.resources["gold"]+=refund
	var count: int = 0
	for row: Dictionary in exam["results"]:
		if not row["admitted"]:
			continue
		count+=1
		if exam["kind"]%3==2:
			var key: String = str(row["uid"])
			var marks: Dictionary = world.academy["honors"].get(key,{"0":0,"1":0})
			var discipline: String = "1" if exam["kind"]<3 else "0"
			marks[discipline]=maxi(marks[discipline],row["mark"])
			world.academy["honors"][key]=marks
	world.post_report("科举武举","公榜与退库","%s录取 %d 人，实支 %d 金，退库 %d 金。" % [TITLES[exam["kind"]],count,exam["spent"],refund])
	return ""


# 快照校验：只接受合法的考期状态、考生编号、金额及不可重复的成绩条目。
static func restore(world: RefCounted,raw: Variant) -> bool:
	if not raw is Array or raw.size()>MAX_ORDERS:
		return false
	var people: Dictionary = {}
	for entry: Dictionary in world.resident_register+world.resident_exits.values():
		for person: Dictionary in entry["people"]:
			people[int(person["profile"]["id"])]=true
	for row: Variant in raw:
		if not row is Dictionary or row.size()!=12 or row.get("phase") not in ["active","review","posted","cancelled"] or not row.get("alert") is String or row["alert"].length()>100:
			return false
		for key: String in ["kind","deadline","date","seats","chief","deputy","reserved","spent"]:
			if not world.Book._integer(row.get(key),0,120000000):
				return false
			row[key]=int(row[key])
		if row["kind"]>=TITLES.size() or row["date"]<row["deadline"]+PREP_DAYS or row["seats"]<1 or row["seats"]>30 or row["reserved"]>1000 or row["spent"]>1000:
			return false
		if (row["chief"]>0 and not people.has(row["chief"])) or (row["deputy"]>0 and not people.has(row["deputy"])):
			return false
		if not row.get("registered") is Array or row["registered"].size()>120 or not row.get("results") is Array or row["results"].size()>row["registered"].size():
			return false
		var seen: Dictionary = {}
		for index: int in range(row["registered"].size()):
			var uid: Variant = row["registered"][index]
			if not world.Book._integer(uid,1,world.next_resident_id-1) or not people.has(int(uid)) or seen.has(int(uid)):
				return false
			row["registered"][index]=int(uid)
			seen[int(uid)]=true
		var admitted: int = 0
		for result: Variant in row["results"]:
			if not result is Dictionary or result.size()!=5 or not result.get("name") is String or not result.get("admitted") is bool:
				return false
			if not world.Book._integer(result.get("uid"),1,world.next_resident_id-1) or not seen.erase(int(result["uid"])) or not world.Book._integer(result.get("mark"),0,100) or not world.Book._integer(result.get("main"),0,100):
				return false
			for key: String in ["uid","mark","main"]:
				result[key]=int(result[key])
			admitted+=int(result["admitted"])
			if result["admitted"] and result["mark"]<CUTS[row["kind"]%3]:
				return false
		if admitted>row["seats"] or (row["phase"]=="review" and row["spent"]>row["reserved"]) or (row["phase"] in ["posted","cancelled"] and row["reserved"]!=0) or (row["phase"] in ["active","cancelled"] and not row["results"].is_empty()):
			return false
		world.exams.append(row)
	return true
