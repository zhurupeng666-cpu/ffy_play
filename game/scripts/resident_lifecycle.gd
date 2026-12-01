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
