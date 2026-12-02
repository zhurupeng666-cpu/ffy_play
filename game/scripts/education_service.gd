## 文件用途：管理学堂和武堂席位、奖学名额、课程日结及可复查的结业记录。
extends RefCounted

const TYPES: Dictionary = {
	"b_academy":{"name":"学堂","capacity":8,"fee":2,"primary":1,"secondary":6,"lesson":"读写算术、经义与事务","tier":1,"days":7,"requires":""},
	"b_martial_school":{"name":"武堂","capacity":6,"fee":3,"primary":0,"secondary":6,"lesson":"体能、武艺与纪律","tier":1,"days":7,"requires":""},
	"b_academy_advanced":{"name":"书院","capacity":6,"fee":4,"primary":1,"secondary":6,"lesson":"经义、财赋与律例","tier":2,"days":10,"requires":"b_academy"},
	"b_academy_imperial":{"name":"国子监","capacity":4,"fee":6,"primary":1,"secondary":6,"lesson":"策论、政务与治理","tier":3,"days":14,"requires":"b_academy_advanced"},
	"b_martial_advanced":{"name":"武馆","capacity":5,"fee":5,"primary":0,"secondary":6,"lesson":"进阶体能、武艺与协作","tier":2,"days":10,"requires":"b_martial_school"},
	"b_martial_imperial":{"name":"武备院","capacity":4,"fee":7,"primary":0,"secondary":6,"lesson":"高阶武艺、训练管理与统筹","tier":3,"days":14,"requires":"b_martial_advanced"}
}
const AID_FEE: int = 1
const AID_SEATS: int = 2
const MENU: Array[String] = ["b_academy","b_academy_advanced","b_academy_imperial","b_martial_school","b_martial_advanced","b_martial_imperial"]


# 存档结构：招生开关、在读名单和结业成绩分别留档。
static func initial() -> Dictionary:
	return {"closed":{},"students":{},"graduates":{}}


# 设施检索：施工中的建筑供详情预览，只有完工设施参与日结。
static func schools(world: RefCounted) -> Dictionary:
	var found: Dictionary = {}
	for record: Dictionary in world.buildings:
		if record["state"]=="ready" and TYPES.has(record["def_id"]):
			found[record["id"]]=record["def_id"]
	return found


# 建校资格：同科下一级完工后才可提交进阶设施，批准时再次核对。
static func construction_requirement(world: RefCounted,kind: String) -> String:
	var prior: String = TYPES.get(kind,{}).get("requires","")
	if prior.is_empty() or schools(world).values().has(prior):
		return ""
	return "请先建成%s" % TYPES[prior]["name"]


# 名册索引：沿用户已认可的个人编号登记，迁出或离世即退出在读候选。
static func _residents(world: RefCounted,day: int) -> Dictionary:
	var found: Dictionary = {}
	for owner: int in range(world.resident_register.size()):
		for person: Dictionary in world.resident_register[owner]["people"]:
			var age: int = world.Register.age(person,day)
			if age>=8 and age<65:
				found[str(person["profile"]["id"])]={"person":person,"owner":owner}
	return found


# 招生开关：关停后继续教完当前学生，空校才允许拆除。
static func set_intake(world: RefCounted,id: String,open: bool) -> bool:
	if not schools(world).has(id):
		return false
	if open:
		world.education["closed"].erase(id)
	else:
		world.education["closed"][id]=true
	return true


# 在读名单：建筑界面和拆除报价读取相同的席位账。
static func roster(world: RefCounted,id: String) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for student: Dictionary in world.education["students"].values():
		if student["school"]==id:
			found.append(student)
	return found


# 课程日结：在读学员先用原有名额，再招新人；每位居民当日只上一个课程。
static func settle(world: RefCounted,day: int) -> Dictionary:
	var places: Dictionary = schools(world)
	var studied: Dictionary = {}
	if places.is_empty():
		return studied
	var residents: Dictionary = _residents(world,day)
	var instructors: Dictionary = world.Academy.teaching(world,places,residents)
	var blocked: Dictionary = instructors.duplicate()
	var active: Dictionary = world.education["students"]
	var graduates: Dictionary = world.education["graduates"]
	for uid: String in active.keys():
		if not residents.has(uid):
			active.erase(uid)
	for id: String in places:
		var kind: String = places[id]
		var course: Dictionary = TYPES[kind]
		if kind in world.Academy.NATIONAL and not world.academy["teachers"].has(id):
			continue
		var pupils: Array = []
		var grants: int = 0
		for uid: String in active:
			if active[uid]["school"]==id:
				pupils.append(uid)
				grants+=int(active[uid]["aid"])
		if not world.education["closed"].has(id) and pupils.size()<course["capacity"]:
			_admit(world,day,id,kind,residents,pupils,grants,blocked)
		var proprietor: int = world.household_economy.get("property",{}).get(id,-1)
		var completed: int = 0
		var withdrawn: int = 0
		for uid: String in pupils:
			var student: Dictionary = active[uid]
			var member: Dictionary = residents[uid]
			var family: Dictionary = world.household_economy["families"][member["owner"]]
			var fee: int = AID_FEE if student["aid"] else int(course["fee"])
			var funded: bool = world.resources["gold"]>0 if student["aid"] else family["cash"]>=fee
			if not funded:
				if day-int(student["since"])>=int(course["days"])*2:
					active.erase(uid)
					withdrawn+=1
				continue
			var school_house: Dictionary = world.household_economy["families"][proprietor] if proprietor>=0 else {}
			if not school_house.is_empty() and school_house["cash"]>1000000-fee:
				continue
			if student["aid"]:
				world.resources["gold"]-=fee
			else:
				if proprietor<0 and world.resources["gold"]>1000000000-fee:
					continue
				family["cash"]-=fee
				family["income"]-=fee
				if proprietor<0:
					world.resources["gold"]+=fee
			if not school_house.is_empty():
				school_house["cash"]+=fee
				school_house["income"]+=fee
			var profile: Dictionary = member["person"]["profile"]
			world.Growth._learn(profile,course["primary"],6+int(course["tier"])*2)
			world.Growth._learn(profile,course["secondary"],2+int(course["tier"]))
			profile["training"]+=1
			student["days"]+=1
			studied[uid]=true
			blocked[uid]=true
			if student["days"]>=course["days"]:
				graduates[uid+":"+kind]=day
				world.Growth._note(profile,"第%d日 %s结业" % [day,course["name"]])
				active.erase(uid)
				completed+=1
		if withdrawn>0:
			world.post_report("民生","学馆退读","%s有 %d 人因长时间缺少学费或助学款退出，席位已释放。" % [course["name"],withdrawn])
		if completed>0:
			world.post_report("民生","教育结业","%s本日有 %d 人修完课程，已登记个人户册。" % [course["name"],completed])
	return studied


# 候选排序：普通席需要当日能付费，保留给贫困户的助学席按潜力、技能与准备度择优。
static func _admit(world: RefCounted,day: int,id: String,kind: String,residents: Dictionary,pupils: Array,grants: int,studied: Dictionary) -> void:
	var course: Dictionary = TYPES[kind]
	var active: Dictionary = world.education["students"]
	var graduates: Dictionary = world.education["graduates"]
	var candidates: Array[Dictionary] = []
	var seed: int = world.household_economy.get("seed",61403)
	for uid: String in residents:
		if active.has(uid) or studied.has(uid) or graduates.has(uid+":"+kind):
			continue
		var prior: String = course["requires"]
		if not prior.is_empty() and not graduates.has(uid+":"+prior):
			continue
		var member: Dictionary = residents[uid]
		var profile: Dictionary = member["person"]["profile"]
		var family: Dictionary = world.household_economy["families"][member["owner"]]
		var ability: int = course["primary"]
		var interest: int = int(profile["potential"][ability])+int(profile["path"]==ability)*15
		if interest<44:
			continue
		var reserve: int = int(family["cash"])
		var aid: bool = reserve<75
		if (aid and (grants>=AID_SEATS or world.resources["gold"]<1)) or (not aid and reserve<int(course["fee"])):
			continue
		var preparation: int = mini(85,30+reserve/4)+int(profile["path"]==ability)*10
		var luck: int = posmod(hash(Vector3i(seed,day/int(course["days"]),profile["id"]+ability*30000)),9)-4
		var score: int = world.Growth.opportunity_score(profile,ability,preparation,profile["training"])+luck
		candidates.append({"uid":uid,"aid":aid,"score":score})
	candidates.sort_custom(func(a:Dictionary,b:Dictionary)->bool:
		return a["uid"].to_int()<b["uid"].to_int() if a["score"]==b["score"] else a["score"]>b["score"])
	var admitted: int = 0
	var aided: int = 0
	for row: Dictionary in candidates:
		if pupils.size()>=course["capacity"]:
			break
		if row["aid"]:
			if grants>=AID_SEATS:
				continue
			grants+=1
			aided+=1
		elif pupils.size()-grants>=int(course["capacity"])-AID_SEATS:
			continue
		var uid: String = row["uid"]
		active[uid]={"school":id,"days":0,"aid":row["aid"],"since":day}
		pupils.append(uid)
		admitted+=1
	if admitted>0:
		world.post_report("民生","学馆招生","%s新收 %d 人，其中 %d 人获助学。" % [course["name"],admitted,aided])


# 退出清理：先结清当日课程，人口日结后立即释放离开本城的学生名额。
static func prune(world: RefCounted) -> void:
	if world.education["students"].is_empty() and world.academy["teachers"].is_empty():
		return
	var residents: Dictionary = _residents(world,world.current_day())
	for uid: String in world.education["students"].keys():
		if not residents.has(uid):
			world.education["students"].erase(uid)
	for id: String in world.academy["teachers"].keys():
		if not residents.has(str(world.academy["teachers"][id])):
			world.academy["teachers"].erase(id)


# 户册查询：显示承读设施、已上课天数、助学待遇和已结业科目。
static func show_person(world: RefCounted,profile: Dictionary) -> String:
	var uid: String = str(profile["id"])
	var lines: PackedStringArray = []
	var row: Dictionary = world.education["students"].get(uid,{})
	if not row.is_empty():
		var kind: String = schools(world).get(row["school"],"")
		if TYPES.has(kind):
			lines.append("%s在读 %d/%d 日%s" % [TYPES[kind]["name"],row["days"],TYPES[kind]["days"]," · 助学名额" if row["aid"] else ""])
	for kind: String in TYPES:
		var date: int = world.education["graduates"].get(uid+":"+kind,0)
		if date>0:
			lines.append("%s第 %d 日结业" % [TYPES[kind]["name"],date])
	return "　".join(lines)


# 快照检查：名额、助学人数、学年和居民编号均与权威数据核对。
static func restore(world: RefCounted,raw: Variant) -> bool:
	if not raw is Dictionary or raw.size()!=3 or not raw.get("closed") is Dictionary or not raw.get("students") is Dictionary or not raw.get("graduates") is Dictionary:
		return false
	var places: Dictionary = schools(world)
	var residents: Dictionary = _residents(world,world.current_day())
	var people: Dictionary = {}
	for entry: Dictionary in world.resident_register+world.resident_exits.values():
		for person: Dictionary in entry["people"]:
			people[str(person["profile"]["id"])]=true
	var total: Dictionary = {}
	var aids: Dictionary = {}
	for id: Variant in raw["closed"]:
		if not places.has(id) or raw["closed"][id]!=true:
			return false
		world.education["closed"][id]=true
	for uid: Variant in raw["students"]:
		var row: Variant = raw["students"][uid]
		if not residents.has(uid) or not row is Dictionary or row.size()!=4 or not places.has(row.get("school")) or not row.get("aid") is bool:
			return false
		if not world.Book._integer(row.get("since"),1,world.last_settled_day) or not world.Book._integer(row.get("days"),0,int(TYPES[places[row["school"]]]["days"])-1) or row["days"]>world.last_settled_day-row["since"]+1:
			return false
		var id: String = row["school"]
		total[id]=int(total.get(id,0))+1
		aids[id]=int(aids.get(id,0))+int(row["aid"])
		if total[id]>TYPES[places[id]]["capacity"] or aids[id]>AID_SEATS or total[id]-aids[id]>int(TYPES[places[id]]["capacity"])-AID_SEATS:
			return false
		var prior: String = TYPES[places[id]]["requires"]
		if not prior.is_empty() and not world.Book._integer(raw["graduates"].get(uid+":"+prior),1,int(row["since"])-1):
			return false
		if raw["graduates"].has(uid+":"+places[id]):
			return false
		world.education["students"][uid]={"school":id,"days":int(row["days"]),"aid":row["aid"],"since":int(row["since"])}
	for key: Variant in raw["graduates"]:
		if not key is String or key.get_slice_count(":")!=2 or not people.has(key.get_slice(":",0)) or not TYPES.has(key.get_slice(":",1)):
			return false
		var course: Dictionary = TYPES[key.get_slice(":",1)]
		var earliest: int = course["days"]
		var prior: String = course["requires"]
		if not prior.is_empty():
			var earlier: Variant = raw["graduates"].get(key.get_slice(":",0)+":"+prior)
			if not world.Book._integer(earlier,1,world.last_settled_day):
				return false
			earliest+=int(earlier)
		if not world.Book._integer(raw["graduates"][key],earliest,world.last_settled_day):
			return false
		world.education["graduates"][key]=int(raw["graduates"][key])
	return true
