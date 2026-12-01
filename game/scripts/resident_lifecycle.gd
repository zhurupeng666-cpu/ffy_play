## 文件用途：在民生结算后处理居民退休，维护在籍人口与可用劳力的差异。
extends RefCounted

const Register = preload("res://scripts/resident_register.gd")
const RETIREMENT_AGE: int = 65


# 退休核算：当日岗位收入完成后办理，保留在籍人数与住房，现有服役名额单独保障。
static func retire(world: RefCounted) -> void:
	var remaining: int = world.population-world.dependents-world.Army.people(world.troops,true)
	var total: int = 0
	for index: int in range(world.resident_register.size()):
		var key: String = str(index)
		var count: int = 0
		for person: Dictionary in world.resident_register[index]["people"]:
			if Register.age(person,world.current_day())>=RETIREMENT_AGE:
				count+=1
		count=mini(count,remaining)
		remaining-=count
		total+=count
		var old: int = int(world.retired_residents.get(key,0))
		if count>old:
			world.post_report("民生","居民退休","%s有 %d 人转为退休，继续计入居民口粮。" % [world.household_name(index),count-old])
		if count>0:
			world.retired_residents[key]=count
		else:
			world.retired_residents.erase(key)
	_reconcile_public(world,total)


# 岗位核减：先释放普通官府施工人手，再释放生产岗位，领主专属人手和服役编额独立。
static func _reconcile_public(world: RefCounted, retired: int) -> void:
	var excess: int = maxi(0,world.public_worker_count()-(world.population-world.dependents-retired))
	var released: int = mini(excess,world.builders-world.estate_builders)
	world.builders-=released
	excess-=released
	for record: Dictionary in world.buildings:
		if excess==0:
			break
		var civil_workers: int = int(record["workers"])-int(world.estate_posts.get(record["id"],0))
		var count: int = mini(excess,civil_workers)
		record["workers"]-=count
		excess-=count


# 退休档案：户号保持稳定，退休人数必须由该户实际可退休成员支撑。
static func restore_retired(world: RefCounted, raw: Variant) -> bool:
	if not raw is Dictionary or raw.size()>world.households.size():
		return false
	for key: Variant in raw:
		if not key is String or not key.is_valid_int() or str(key.to_int())!=key or key.to_int()<0 or key.to_int()>=world.households.size():
			return false
		var count: int = 0
		for person: Dictionary in world.resident_register[key.to_int()]["people"]:
			if Register.age(person,world.current_day())>=RETIREMENT_AGE:
				count+=1
		if not Register._whole(raw[key],1,count):
			return false
		world.retired_residents[key]=int(raw[key])
	return true


# 人口退出：当日粮饷结清后记录离世、迁出意向和实际迁出。
static func advance_exits(world: RefCounted) -> int:
	var departures: int = 0
	var shortage: int = world.last_food_ledger.get("shortage",0)
	var military: int = world.Army.people(world.troops,true)
	var day: int = world.current_day()
	var seed: int = world.household_economy["seed"]
	for index: int in range(world.households.size()):
		var family: Dictionary = world.households[index]
		var record: Dictionary = world.resident_register[index]
		var people: Array = record["people"]
		if people.is_empty():
			continue
		var key: String = str(index)
		var entry: Dictionary = world.resident_exits.get(key,{"streak":0,"notice":0,"closed":"","day":0,"people":[],"name":"","address":""})
		var owner_before: String = world.household_name(index)
		var removed_head: bool = false
		for person_index: int in range(people.size()-1,-1,-1):
			var person: Dictionary = people[person_index]
			var years: int = Register.age(person,day)
			var space: int = world.population-world.dependents-military
			if years<75 or space<=0 or posmod(day-int(person["majority"]),120)!=0:
				continue
			var risk: int = 100 if years>=92 else (years-74)*4
			if posmod(hash(Vector3i(seed+index,int(person["majority"]),day)+Vector3i(0,person_index,0)),100)>=risk:
				continue
			entry["people"].append({"name":person["name"],"majority":person["majority"],"day":day,"reason":"离世","profile":person["profile"]})
			removed_head=removed_head or person["name"]+"家"==owner_before
			people.remove_at(person_index)
			family["adults"]-=1
			world.population-=1
			departures+=1
			world.post_report("民生","居民离世","%s于第 %d 日离世，已登记户册。" % [person["name"],day])
		if people.is_empty():
			_close_household(world,index,entry,"绝户",owner_before)
		else:
			if removed_head:
				_vacate_office(world,index)
				if family["adults"]==0:
					world.post_report("民生","未成年户产托管","%s只有未成年继承人，原户保留产业与居所。" % owner_before)
				else:
					world.post_report("民生","户主交接","%s的在籍成员接续户产，现为%s。" % [owner_before,world.household_name(index)])
			var work: Dictionary = world.resident_activity.get(index,{})
			var unmet: int = mini(shortage,int(work.get("unmet",0)))
			shortage-=unmet
			var seeking: bool = world.household_workers(index)>0 and not work.get("working",true) and world.household_economy["families"][index]["cash"]<20
			var pressure: bool = unmet>0 or record["address"].is_empty() or seeking
			if pressure:
				entry["streak"]=mini(6,int(entry["streak"])+1)
				if entry["streak"]==6 and entry["notice"]==0:
					entry["notice"]=day
					world.post_report("民生","迁出意向","%s连续遇到居住、生计或口粮困难，三日后复核。" % world.household_name(index))
				elif entry["notice"]>0 and day>=int(entry["notice"])+3 and world.population-world.dependents-int(family["adults"])>=military:
					var moved: int = people.size()
					for person: Dictionary in people:
						entry["people"].append({"name":person["name"],"majority":person["majority"],"day":day,"reason":"迁出","profile":person["profile"]})
					world.population-=moved
					world.dependents-=family["children"].size()
					family["adults"]=0
					family["children"].clear()
					people.clear()
					departures+=moved
					_close_household(world,index,entry,"迁出",owner_before)
			else:
				if entry["notice"]>0:
					world.post_report("民生","撤回迁出","%s生计已改善，撤回迁出意向。" % world.household_name(index))
				entry["streak"]=0
				entry["notice"]=0
		if entry["streak"]>0 or not entry["people"].is_empty() or not entry["closed"].is_empty():
			world.resident_exits[key]=entry
		else:
			world.resident_exits.erase(key)
	return departures


# 托管结束：第一位继承人到达成年日时接任户主，原账与产业继续使用。
static func note_adult_heirs(world: RefCounted) -> void:
	var day: int = world.current_day()
	for key: String in world.resident_exits:
		var history: Dictionary = world.resident_exits[key]
		if not history["closed"].is_empty() or history["people"].is_empty():
			continue
		var people: Array = world.resident_register[key.to_int()]["people"]
		if people.any(func(person:Dictionary)->bool: return person["majority"]==day) and not people.any(func(person:Dictionary)->bool: return person["majority"]<day):
			world.post_report("民生","继承人成年","%s成年接任户主，托管结束。" % world.household_name(key.to_int()))


# 空户结清：原户号封存，挂起产业，释放待批地块和任职，清算金留在原户账。
static func _close_household(world: RefCounted,index: int,entry: Dictionary,reason: String,name: String) -> void:
	entry["closed"]=reason
	entry["day"]=world.current_day()
	entry["name"]=name
	entry["address"]=world.resident_register[index]["address"]
	entry["streak"]=0
	entry["notice"]=0
	world.resident_register[index]["address"]=""
	var assets: Dictionary = world.household_economy["families"][index]
	assets["occupation"]="已迁出" if reason=="迁出" else "户籍注销"
	world.building_permits.assign(world.building_permits.filter(func(item:Dictionary)->bool: return item["owner"]!=index))
	world.chancery["claims"]=world.chancery["claims"].filter(func(item:Dictionary)->bool: return item["owner"]!=index)
	_vacate_office(world,index)
	world.post_report("民生","住户"+reason,"%s已结清当日账。在册人口已调整，原有产业进入交接清单。" % name)


# 任职交割：户产可以继承，原户主的职务空缺后由玩家重新任命。
static func _vacate_office(world: RefCounted,index: int) -> void:
	if world.household_economy["civil"]==index:
		world.household_economy["civil"]=-1
	if world.household_economy["general"]==index:
		world.household_economy["general"]=-1
		world.household_economy["legion"]=""


# 退出档案校验：空户必须有历史记录，离世和迁出日期不得晚于当前日。
static func restore_exits(world: RefCounted,raw: Variant,profiles: bool = false) -> bool:
	if not raw is Dictionary or raw.size()>world.households.size():
		return false
	var day: int = world.current_day()
	for key: Variant in raw:
		if not key is String or not key.is_valid_int() or str(key.to_int())!=key or key.to_int()<0 or key.to_int()>=world.households.size():
			return false
		var entry: Variant = raw[key]
		if not entry is Dictionary or entry.size()!=7 or entry.get("closed") not in ["","绝户","迁出"] or not entry.get("people") is Array:
			return false
		var active: bool = not world.resident_register[key.to_int()]["people"].is_empty()
		if active!=entry["closed"].is_empty() or not Register._whole(entry.get("day"),0 if active else 1,0 if active else day):
			return false
		if not Register._whole(entry.get("streak"),0,6) or not Register._whole(entry.get("notice"),0,day) or (not active and entry["people"].is_empty()):
			return false
		if not entry.get("name") is String or entry["name"].length()>20 or not entry.get("address") is String or entry["address"].length()>32 or (not active and entry["name"].is_empty()):
			return false
		var history: Array = []
		for member: Variant in entry["people"]:
			if not member is Dictionary or member.size() not in ([5] if profiles else [4,5]) or member.get("reason") not in ["离世","迁出"] or not member.get("name") is String or member["name"].is_empty() or member["name"].length()>12:
				return false
			if not Register._whole(member.get("majority"),-12000000,day+120) or not Register._whole(member.get("day"),1,day):
				return false
			var normalized: Dictionary = {"name":member["name"],"majority":int(member["majority"]),"day":int(member["day"]),"reason":member["reason"]}
			if profiles:
				var profile: Dictionary = world.Growth.normalize(member.get("profile"),day)
				if profile.is_empty():
					return false
				normalized["profile"]=profile
			history.append(normalized)
		world.resident_exits[key]={"streak":int(entry["streak"]),"notice":int(entry["notice"]),"closed":entry["closed"],"day":int(entry["day"]),"people":history,"name":entry["name"],"address":entry["address"]}
	for index: int in range(world.households.size()):
		if world.resident_register[index]["people"].is_empty() and not world.resident_exits.has(str(index)):
			return false
	return true
