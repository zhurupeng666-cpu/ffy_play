## 文件用途：办理文武考试、院校呈报资格、国有院校的教习和工程承包。
extends RefCounted

const NATIONAL: Array[String] = ["b_academy_imperial","b_martial_imperial"]
const CIVIL: int = 1
const MARTIAL: int = 0
const EXAM_PERIOD: int = 7
const TEACHER_PASS: int = 25
const SPONSOR_PASS: int = 29
const WAGE: int = 3
const TENDER_BUDGET: int = 36
const SHIFT: int = 2


# 档案：个人考试、国有院校教习和未结工程分别记录。
static func initial() -> Dictionary:
	return {"honors":{},"teachers":{},"contracts":{}}


# 考试：每期每人只选文武一科，按知识与实务评分，临场波动不超过五分。
static func examine(world: RefCounted,day: int) -> void:
	if day%EXAM_PERIOD!=1:
		return
	var seed: int = world.household_economy.get("seed",61403)
	var awards: Array[int] = [0,0]
	for owner: int in range(world.resident_register.size()):
		for person: Dictionary in world.resident_register[owner]["people"]:
			var age: int = world.Register.age(person,day)
			if age<18 or age>=65:
				continue
			var profile: Dictionary = person["profile"]
			var uid: String = str(profile["id"])
			var skills: Array = profile["skills"]
			var martial: float = skills[0]*0.035+skills[6]*0.04+skills[3]*0.025
			var civil: float = skills[1]*0.045+skills[2]*0.035+skills[6]*0.02
			var history: Dictionary = world.academy["honors"].get(uid, {"0":0,"1":0})
			var subject: int = CIVIL if civil>=martial else MARTIAL
			if history[str(subject)]>=SPONSOR_PASS:
				subject=1-subject
			var preparation: float = civil if subject==CIVIL else martial
			var mark: int = clampi(roundi(preparation)+posmod(hash(Vector3i(seed,day,profile["id"])),11)-5,0,100)
			var key: String = str(subject)
			if mark>history[key]:
				if history[key]<TEACHER_PASS and mark>=TEACHER_PASS:
					awards[subject]+=1
				if mark>=SPONSOR_PASS and history[key]<SPONSOR_PASS:
					world.Growth._note(profile,"第%d日 获%s资格" % [day,"大儒" if subject==CIVIL else "武将教习"])
				history[key]=mark
				world.academy["honors"][uid]=history
	if awards[0]+awards[1]>0:
		world.post_report("臣属","文武考试取士","科举新取教习 %d 人，武举新取教习 %d 人，可供国有院校选聘。" % [awards[1],awards[0]])


# 呈报资格：民间文校由大儒署名，武校由在任武将或经武举取得教习资格的武将署名。
static func sponsors(world: RefCounted,kind: String) -> Array[int]:
	var result: Array[int] = []
	var course: Dictionary = world.Education.TYPES.get(kind,{})
	if course.is_empty():
		return result
	var discipline: int = course["primary"]
	for owner: int in range(world.resident_register.size()):
		if world.households[owner]["adults"]<=0:
			continue
		if discipline==MARTIAL and world.household_economy.get("general",-1)==owner:
			result.append(owner)
			continue
		for person: Dictionary in world.resident_register[owner]["people"]:
			var age: int = world.Register.age(person,world.current_day())
			if age<18 or age>=65:
				continue
			if score(world,person["profile"]["id"],discipline)>=SPONSOR_PASS:
				result.append(owner)
				break
	return result


# 个人成绩：只使用实考档案，未应试或未取得合格分者不能被国有院校选聘。
static func score(world: RefCounted,uid: int,discipline: int) -> int:
	return world.academy["honors"].get(str(uid),{}).get(str(discipline),0)


# 户册考绩：公开最高实考成绩和达到的任教或呈报资格。
static func exam_record(world: RefCounted,uid: int) -> String:
	var results: PackedStringArray = []
	for subject: int in [CIVIL,MARTIAL]:
		var mark: int = score(world,uid,subject)
		if mark<=0:
			continue
		var exam: String = "科举" if subject==CIVIL else "武举"
		var appointment: String = " · 大儒" if subject==CIVIL else " · 武将教习"
		var rank: String = appointment if mark>=SPONSOR_PASS else (" · 可任教" if mark>=TEACHER_PASS else "")
		results.append("%s %d 分%s" % [exam,mark,rank])
	return "　".join(results)


# 教习选派：一人每日最多教授一所国有院校，缺合格教习即暂停该校课程。
static func teaching(world: RefCounted,places: Dictionary,residents: Dictionary) -> Dictionary:
	var used: Dictionary = {}
	world.academy["teachers"].clear()
	for id: String in places:
		if places[id] not in NATIONAL:
			continue
		var discipline: int = world.Education.TYPES[places[id]]["primary"]
		var best: int = -1
		var best_score: int = TEACHER_PASS-1
		for uid: String in residents:
			var person: Dictionary = residents[uid]["person"]
			var adult: bool = person["majority"]<=world.current_day()
			if not adult or used.has(uid) or world.education["students"].has(uid):
				continue
			var mark: int = score(world,uid.to_int(),discipline)
			if mark>best_score or (mark==best_score and best>=0 and uid.to_int()<best):
				best=uid.to_int()
				best_score=mark
		if best>0:
			world.academy["teachers"][id]=best
			used[str(best)]=true
	return used


# 名称查询：展示选中的个人教习，而非仅显示所在户。
static func teacher_name(world: RefCounted,uid: int) -> String:
	for entry: Dictionary in world.resident_register:
		for person: Dictionary in entry["people"]:
			if person["profile"]["id"]==uid:
				return person["name"]
	return "待复核"


# 招标立项：国库锁定统一工程款，材料和地块由原建设命令登记。
static func publish(world: RefCounted,id: String) -> void:
	world.resources["gold"]-=TENDER_BUDGET
	world.academy["contracts"][id]={"owner":-1,"crew":{},"day":0}
	world.post_report("工程","国有院校招标","院校工程已发标，预留 %d 金，承建户招齐两人后开工。" % TENDER_BUDGET)


# 工程撮合：有家资的商户报价，选出最低价承建户，再从真实空闲劳力中聘用两人。
static func award(world: RefCounted) -> void:
	for order: Dictionary in world.academy["contracts"].values():
		order["crew"]={}
	for id: String in world.academy["contracts"]:
		var order: Dictionary = world.academy["contracts"][id]
		var owner: int = order["owner"]
		if owner<0 or world.households[owner]["adults"]==0:
			var low: int = TENDER_BUDGET+1
			owner=-1
			for candidate: int in range(world.households.size()):
				var family: Dictionary = world.household_economy["families"][candidate]
				if world.households[candidate]["adults"]<=0 or world.HouseEconomy.worth(world,candidate)<240 or family["cash"]<2*WAGE:
					continue
				var bid: int = 24+posmod(hash(Vector2i(candidate,int(id.get_slice("_",1)))),13)
				if bid<low:
					low=bid
					owner=candidate
			order["owner"]=owner
			order["bid"]=low if owner>=0 else 0
			if owner>=0:
				world.post_report("工程","国有院校工程中标","%s以 %d 金中标 %s，开始招工。" % [world.household_name(owner),low,id])
		if owner<0:
			continue
		var family: Dictionary = world.household_economy["families"][owner]
		if family["cash"]<WAGE*SHIFT:
			continue
		var reserved: Dictionary = world.Works.Labor.assigned(world)
		var public: Dictionary = world.Works.Labor.public_slots(world,reserved)
		var private: Dictionary = world.private_crews(reserved,public)["homes"]
		var left: int = SHIFT
		var crew: Dictionary = {}
		for offset: int in range(world.households.size()):
			var candidate: int = (world.current_day()+offset)%world.households.size()
			if candidate==owner:
				continue
			var free: int = world.household_workers(candidate)-int(reserved.get(candidate,0))-int(public.get(candidate,0))-int(private.get(candidate,0))
			var count: int = mini(left,maxi(0,free))
			if count>0:
				crew[str(candidate)]=count
				left-=count
			if left==0:
				break
		if left>0:
			continue
		order["crew"]=crew
		order["day"]=world.current_day()
		family["cash"]-=WAGE*SHIFT
		for key: String in crew:
			var worker: Dictionary = world.household_economy["families"][key.to_int()]
			worker["cash"]=mini(1000000,int(worker["cash"])+crew[key]*WAGE)


# 工时与结算：承建方工班推进正式工地，完工支付一次并将当天人手留在公共占用账。
static func advance(world: RefCounted) -> void:
	for record: Dictionary in world.buildings:
		var id: String = record["id"]
		var order: Dictionary = world.academy["contracts"].get(id,{})
		if order.is_empty() or order["crew"].is_empty() or order["day"]!=world.current_day():
			continue
		record["work_done"]=mini(record["work_required"],int(record["work_done"])+1)
		if record["work_done"]!=record["work_required"]:
			continue
		record["state"]="ready"
		var family: Dictionary = world.household_economy["families"][order["owner"]]
		family["cash"]=mini(1000000,int(family["cash"])+order["bid"])
		world.resources["gold"]=mini(1000000000,int(world.resources["gold"])+TENDER_BUDGET-order["bid"])
		for key: String in order["crew"]:
			world.completed_road_shifts[key]=int(world.completed_road_shifts.get(key,0))+int(order["crew"][key])
		world.post_report("工程","国有院校工程验收","%s完工，已向%s支付 %d 金。" % [world.Education.TYPES[record["def_id"]]["name"],world.household_name(order["owner"]),order["bid"]])
		world.academy["contracts"].erase(id)


# 读档校验：核对个人成绩、国家院校和未完工工程，防止保存重复工资或无主工地。
static func restore(world: RefCounted,raw: Variant) -> bool:
	if not raw is Dictionary or raw.size()!=3:
		return false
	for section: String in ["honors","teachers","contracts"]:
		if not raw.get(section) is Dictionary:
			return false
	var people: Dictionary = {}
	for entry: Dictionary in world.resident_register+world.resident_exits.values():
		for person: Dictionary in entry["people"]:
			people[str(person["profile"]["id"])]=true
	for uid: Variant in raw["honors"]:
		var marks: Variant = raw["honors"][uid]
		if not people.has(uid) or not marks is Dictionary or marks.size()!=2:
			return false
		for subject: String in ["0","1"]:
			if not world.Book._integer(marks.get(subject),0,100):
				return false
		world.academy["honors"][uid]={"0":int(marks["0"]),"1":int(marks["1"])}
	for section: String in ["teachers","contracts"]:
		var found: int = 0
		for building: Dictionary in world.buildings:
			var id: String = building["id"]
			var kind: String = building["def_id"]
			if not raw[section].has(id):
				continue
			found+=1
			var row: Variant = raw[section][id]
			if kind not in NATIONAL or world.HouseEconomy.owns(world,id):
				return false
			if section=="teachers":
				if building["state"]!="ready" or not world.Book._integer(row,1,world.next_resident_id-1) or score(world,int(row),world.Education.TYPES[kind]["primary"])<TEACHER_PASS:
					return false
				world.academy[section][id]=int(row)
			else:
				if building["state"]!="constructing" or not row is Dictionary or row.size() not in [3,4] or not row.get("crew") is Dictionary:
					return false
				if not world.Book._integer(row.get("owner"),-1,world.households.size()-1) or not world.Book._integer(row.get("day"),0,world.current_day()) or not world.Book._integer(row.get("bid",0),0,TENDER_BUDGET):
					return false
				var crew: Dictionary = {}
				var count: int = 0
				for key: Variant in row["crew"]:
					if not key is String or not key.is_valid_int() or str(key.to_int())!=key or key.to_int()<0 or key.to_int()>=world.households.size() or not world.Book._integer(row["crew"][key],1,world.household_workers(key.to_int())):
						return false
					crew[key]=int(row["crew"][key])
					count+=crew[key]
				if count not in [0,SHIFT] or (count>0 and (row["owner"]<0 or row.get("bid",0)<24 or row["day"]!=world.current_day())):
					return false
				var order: Dictionary = {"owner":int(row["owner"]),"crew":crew,"day":int(row["day"])}
				if row.has("bid"):
					order["bid"]=int(row["bid"])
				world.academy[section][id]=order
		if found!=raw[section].size():
			return false
	return true
