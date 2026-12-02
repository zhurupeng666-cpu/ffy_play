## 文件用途：为道路承包分配真实住户劳力，管理工资、招工期限和可续聘工班。
extends RefCounted

const MINIMUM: int = 2
const TARGET: int = 4
const START_WAGE: int = 3
const MAX_WAGE: int = 6


# 工班账：招工日、工钱及承建户雇来的居民按户记录。
static func blank() -> Dictionary:
	return {"crew":{},"wage":0,"paid_day":0,"deadline":0,"alerted":false}


# 人数模块：旧合同沿用原工班，新合同只使用实际招到的工人。
static func count(order: Dictionary) -> int:
	if not order.has("hire"):
		return 2
	var total: int = 0
	for amount: int in order["hire"]["crew"].values():
		total+=amount
	return total


# 人口占用：未出工的预招工班也占用共享劳力，避免两位承建商聘用同一人。
static func assigned(world: RefCounted) -> Dictionary:
	var totals: Dictionary = {}
	for key: String in world.completed_road_shifts:
		totals[int(key)]=world.completed_road_shifts[key]
	for order: Dictionary in world.royal_works["roads"]:
		for key: String in order.get("hire",{}).get("crew",{}):
			var owner: int = int(key)
			totals[owner]=int(totals.get(owner,0))+int(order["hire"]["crew"][key])
	for school: Dictionary in world.academy["contracts"].values():
		for key: String in school["crew"]:
			var owner: int = key.to_int()
			totals[owner]=int(totals.get(owner,0))+int(school["crew"][key])
	return totals


# 人口余额：官职与已有生产岗位先占用成年人，再把剩余人手开放给招工。
static func public_slots(world: RefCounted, contracted: Dictionary) -> Dictionary:
	var distribution: Dictionary = {}
	var left: int = world.public_worker_count()
	for step: int in range(world.households.size()):
		var owner: int = (world.current_day()+step)%world.households.size()
		var size: int = mini(maxi(0,left),world.household_workers(owner)-int(contracted.get(owner,0)))
		distribution[owner]=size
		left-=size
	return distribution


# 预计工期：参考求职余额、商人现款和报价可用于人工的部分，单位为半日。
static func estimate(cash: int, available: int, margin: int) -> int:
	var workers: int = mini(TARGET,mini(available,mini(cash,margin)/START_WAGE))
	if workers<MINIMUM:
		return 4
	return 1 if workers==TARGET else 2


# 日换班：按工资优先撮合，缺工、付不起工资或逾期的工程都留在订单上。
static func hire(world: RefCounted) -> void:
	var ordered: Array = []
	for order: Dictionary in world.royal_works["roads"]:
		if order["owner"]<0 or not order.has("hire"):
			continue
		var crew: Dictionary = order["hire"]
		if crew["paid_day"]!=world.current_day():
			crew["crew"]={}
		if world.households[order["owner"]]["adults"]==0:
			continue
		var ceiling: int = wage_ceiling(world,order)
		crew["wage"]=clampi(START_WAGE+maxi(0,world.current_day()-order["due"]),1,ceiling)
		ordered.append(order)
	ordered.sort_custom(func(a:Dictionary,b:Dictionary)->bool: return a["hire"]["wage"]>b["hire"]["wage"])
	for order: Dictionary in ordered:
		_match(world,order)


# 工钱上限：至少给两人留工资，旧低价合同也不会因自动涨薪只剩一个岗位。
static func wage_ceiling(world: RefCounted, order: Dictionary) -> int:
	var materials: int = world.Works.price(world.Works.ROAD_STOCK.x,world.Works.ROAD_STOCK.y)
	return clampi((order["bid"]-materials)/MINIMUM,1,MAX_WAGE)


# 匹配模块：家庭按工资与自营机会比较，同一天先获得工资的工班先锁定人手。
static func _match(world: RefCounted, order: Dictionary) -> void:
	var terms: Dictionary = order["hire"]
	var day: int = world.current_day()
	if terms["paid_day"]==day:
		return
	if day>terms["deadline"] and world.Works.road_site(world,order["cell"]).is_empty():
		if not terms["alerted"]:
			terms["alerted"]=true
			world.post_report("工程","道路招工逾期","%s未能为 (%d,%d) 招齐工人，可在皇家工程中延期或重新招标。" % [world.household_name(order["owner"]),order["cell"][0],order["cell"][1]])
		return
	var available: int = mini(TARGET,world.idle_workers())
	var families: Array = world.household_economy["families"]
	var contractor: Dictionary = families[order["owner"]]
	var wage: int = terms["wage"]
	var margin: int = order["bid"]-world.Works.price(world.Works.ROAD_STOCK.x,world.Works.ROAD_STOCK.y)
	available=mini(available,mini(contractor["cash"],margin)/wage)
	var active: Dictionary = assigned(world)
	var public: Dictionary = public_slots(world,active)
	var private: Dictionary = world.private_crews(active,public)["homes"]
	for offset: int in range(families.size()):
		if available<=0:
			break
		var owner: int = (day+offset)%families.size()
		if owner==order["owner"]:
			continue
		var household: Dictionary = families[owner]
		var preference: int = 2+int(household["land"]>=5)+int(household["boats"]>0)+posmod(hash(Vector2i(owner,day)),2)
		if wage<preference:
			continue
		var spare: int = world.household_workers(owner)-int(active.get(owner,0))-int(public[owner])-int(private.get(owner,0))
		var chosen: int = mini(available,spare)
		if chosen>0:
			terms["crew"][str(owner)]=chosen
			available-=chosen
	if count(order)<MINIMUM:
		return
	var cost: int = count(order)*wage
	contractor["cash"]-=cost
	terms["paid_day"]=day
	for key: String in terms["crew"]:
		var household: Dictionary = families[int(key)]
		household["cash"]=mini(1000000,household["cash"]+terms["crew"][key]*wage)
		if household.has("income"):
			household["income"]+=terms["crew"][key]*wage


# 出勤判断：承建商付过当日工资且招齐最低人数才允许推进。
static func working(world: RefCounted, order: Dictionary) -> bool:
	return world.households[order["owner"]]["adults"]>0 and (not order.has("hire") or (count(order)>=MINIMUM and order["hire"]["paid_day"]==world.current_day()))


# 合同校验：只还原合法户号、每户人数、工资与期限。
static func restore(world: RefCounted, raw: Variant) -> Variant:
	if not raw is Dictionary or raw.size()!=5 or not raw.get("crew") is Dictionary or not raw.get("alerted") is bool:
		return null
	var result: Dictionary=blank()
	for key: String in ["wage","paid_day","deadline"]:
		var maximum: int = 6 if key=="wage" else (world.current_day() if key=="paid_day" else world.current_day()+2)
		if not world.Book._integer(raw.get(key),1 if key=="deadline" else 0,maximum):
			return null
		result[key]=int(raw[key])
	result["alerted"]=raw["alerted"]
	var total: int=0
	for key: Variant in raw["crew"]:
		if not key is String or not key.is_valid_int() or str(key.to_int())!=key or key.to_int()<0 or key.to_int()>=world.households.size():
			return null
		if not world.Book._integer(raw["crew"][key],1,world.households[key.to_int()]["adults"]):
			return null
		result["crew"][key]=int(raw["crew"][key])
		total+=result["crew"][key]
	return result if total<=TARGET else null
