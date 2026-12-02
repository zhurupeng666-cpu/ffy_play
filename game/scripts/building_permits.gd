## 文件用途：保留奏章中的建造申请、地块和宅院资格，批准时才扣费开工。
extends RefCounted

const Build = preload("res://scripts/construction_service.gd")
const Market = preload("res://scripts/district_market.gd")
const Book = preload("res://scripts/memorial_book.gd")
const Catalog = Build.Catalog
const TITLES: Array[String] = ["","殷实商宅","豪商大院","江南园林府邸","防御堡垒府邸"]
const WEALTH: Array[int] = [0,350,750,1500,1050]
const MAX_PENDING_DAYS: int = 9
const GOLD: Array[int] = [0,160,260,420,350]


# 等级模块：资产决定可负担等级，现有文武职务给出额外准入。
static func manor_level(world: RefCounted, owner: int) -> int:
	var value: int = world.HouseEconomy.worth(world,owner)
	var military: bool = world.household_economy["general"]==owner
	var civil: bool = world.household_economy["civil"]==owner
	if military and value>=WEALTH[4]:
		return 4
	if value>=WEALTH[3] or (civil and value>=1050):
		return 3
	if value>=WEALTH[2] or ((military or civil) and value>=500):
		return 2
	return 1 if value>=WEALTH[1] else 0


# 费用模块：私人开工向皇家买木石，等级越高需要的材料和营造费越多。
static func costs(kind: String, level: int) -> Vector3i:
	if kind=="b_manor":
		return Vector3i(28+8*(level-1),16+7*(level-1),GOLD[level])
	var definition: Resource = Catalog.find(kind)
	if kind in preload("res://scripts/education_service.gd").MENU:
		return Vector3i(definition.cost["wood"],definition.cost["stone"],definition.cost["gold"])
	return Vector3i(12,6,2 if kind=="b_house" else 95)


# 标题模块：奏章、地图和居民册复用同一组院名。
static func title(kind: String, level: int) -> String:
	return TITLES[level] if kind=="b_manor" else Catalog.find(kind).display_name


# 申请时效：超期释放地块并留档，居民可按当前条件重新报建。
static func expire(world: RefCounted) -> void:
	for index: int in range(world.building_permits.size()-1,-1,-1):
		var item: Dictionary = world.building_permits[index]
		if world.current_day()-item["day"]<MAX_PENDING_DAYS:
			continue
		world.building_permits.remove_at(index)
		world.post_report("工程","建造申请到期","%s (%d,%d) 已释放预留地块。" % [title(item["kind"],item["level"]),item["cell"][0],item["cell"][1]])


# 民生顺序：将粮仓与民田先列出，其次是住宅和道路，同类则先处理旧申请。
static func priority(item: Dictionary) -> int:
	return {"b_granary":0,"b_house":1,"b_road":2}.get(item["kind"],3) if item.has("kind") else 0


# 占地模块：待批位置可见且不可重复提交，但此时没有工程实例和支出。
static func reserved(permits: Array) -> Dictionary:
	var result: Dictionary = {}
	for item: Dictionary in permits:
		var here := Vector2i(item["cell"][0],item["cell"][1])
		var definition: Resource = Catalog.for_construction(item["kind"],item["large"])
		for cell: Vector2i in Build.Placement.footprint_cells(here,definition.footprint):
			result[cell]="pending-permit"
	return result


# 申请入口：冻结位置与级别并发奏章，私户同类项目不能重复呈报。
static func submit(world: RefCounted, kind: String, here: Vector2i, large: bool, owner: int = -1, level: int = 1) -> bool:
	if world.building_permits.size()>=100 or not world.Education.construction_requirement(world,kind).is_empty():
		return false
	if world.Education.TYPES.has(kind) and not world.Academy.sponsors(world,kind).has(owner):
		return false
	large=large or kind=="b_road"
	for item: Dictionary in world.building_permits:
		if owner!=-1 and item["owner"]==owner and item["kind"]==kind:
			return false
	var definition: Resource = Catalog.for_construction(kind,large)
	var legal: bool = definition!=null and (owner>=0 or owner==-2 or (definition.buildable and kind not in ["b_farm","b_fishery"]))
	if not legal:
		return false
	var occupied: Dictionary = world.occupied_cells()
	if kind=="b_manor":
		if not Build.Streets.Capital.OUTER.encloses(Rect2i(here,definition.footprint)):
			return false
		occupied=world.HouseEconomy._estate_buffer(world,occupied)
	if not Build.Placement.check_building(here,definition,occupied,true)["ok"]:
		return false
	world.building_permits.append({"kind":kind,"cell":[here.x,here.y],"large":large,"owner":owner,"level":level,"day":world.current_day()})
	return true


# 审批入口：失败保留原请示；批准后才建立合同或扣料开工。
static func rule(world: RefCounted, item: Dictionary, approved: bool, tender: bool = false) -> Dictionary:
	var index: int = world.building_permits.find(item)
	if index<0:
		return {"reason":"申请已处理"}
	world.building_permits.remove_at(index)
	var where := Vector2i(item["cell"][0],item["cell"][1])
	var name: String = title(item["kind"],item["level"])
	var source: String = world.household_name(item["owner"]) if item["owner"]>=0 else ("街坊" if item["owner"]==-2 else "城建")
	if not approved:
		world.post_report("工程","驳回建造申请","%s · %s (%d,%d)" % [source,name,where.x,where.y])
		return {"reason":""}
	var result: Dictionary
	if world.Education.TYPES.has(item["kind"]):
		result=_begin_school(world,item,where,tender)
	elif item["owner"]==-1:
		result=world.Works.publish(world,where) if item["kind"]=="b_road" else Build.execute(world,item["kind"],where,Crypto.new().generate_random_bytes(16).hex_encode(),item["large"])
	else:
		result=_begin_private(world,item,where)
	if not result["ok"]:
		world.building_permits.insert(index,item)
		return {"reason":result.get("reason","暂不能开工")}
	world.post_report("工程","准予建造","%s · %s (%d,%d)" % [source,name,where.x,where.y])
	return {"reason":"","id":result.get("building_id","")}


# 院校批复：呈报人保持署名，国有项目只走国库建设或招标，民间学馆由申请户出资。
static func _begin_school(world: RefCounted,item: Dictionary,here: Vector2i,tender: bool) -> Dictionary:
	var kind: String = item["kind"]
	var owner: int = item["owner"]
	if not world.Academy.sponsors(world,kind).has(owner):
		return {"ok":false,"reason":"须由同科大儒或武将重新呈报"}
	var gate: String = world.Education.construction_requirement(world,kind)
	if not gate.is_empty():
		return {"ok":false,"reason":gate}
	if kind in world.Academy.NATIONAL:
		var definition: Resource = Catalog.find(kind)
		if tender and world.resources["gold"]<int(definition.cost["gold"])+world.Academy.TENDER_BUDGET:
			return {"ok":false,"reason":"国库不足以预留院校工程款"}
		var result: Dictionary = Build.execute(world,kind,here,Crypto.new().generate_random_bytes(16).hex_encode(),false,true)
		if result["ok"] and tender:
			world.Academy.publish(world,result["building_id"])
		return result
	return _begin_private(world,item,here)


# 私建复检：资金与用地实时复核，原住户声明、门向及宅院等级随工地落档。
static func _begin_private(world: RefCounted, item: Dictionary, here: Vector2i) -> Dictionary:
	var kind: String = item["kind"]
	var owner: int = item["owner"]
	var level: int = item["level"]
	var definition: Resource = Catalog.for_construction(kind,item["large"])
	var occupied: Dictionary = world.occupied_cells()
	if kind=="b_manor":
		occupied=world.HouseEconomy._estate_buffer(world,occupied)
	if not Build.Placement.check_building(here,definition,occupied,true)["ok"] or world.buildings.size()+world.Works.pending_slots(world)>=256 or world.next_building_id>=1000000:
		return {"ok":false,"reason":"原地块或建筑名额不足"}
	var front: int = Build.Streets.direction(here,definition.footprint,Build.Streets.network(world.buildings,true))
	if kind in ["b_house","b_manor"] and front<0:
		return {"ok":false,"reason":"建筑入口需要接通完工道路"}
	if owner>=0:
		var family: Dictionary = world.household_economy["families"][owner]
		var cost: Vector3i = costs(kind,level)
		var allowed: int = manor_level(world,owner) if kind=="b_manor" else 1
		if world.households[owner]["adults"]<=0 or (level==4 and allowed!=4) or (level<4 and level>mini(3,allowed)):
			return {"ok":false,"reason":"申请人的劳力或宅院资格已变化"}
		if family["cash"]<cost.z+world.Works.price(cost.x,cost.y) or not world.Works.buy(world,family,cost.x,cost.y):
			return {"ok":false,"reason":"申请人资金或皇家木石不足"}
		family["cash"]-=cost.z
		family["income"]-=cost.z
	var work: int = 26+level*5 if kind=="b_manor" else (14 if kind=="b_house" else 18)
	if world.Education.TYPES.has(kind):
		work=int(definition.build_work)
	var id: String = Market.found(world,here,definition,work)
	var record: Dictionary = world.buildings.back()
	record["level"]=level
	if front>=0 and kind!="b_market":
		record["front"]=front
	if kind=="b_house":
		world.royal_works["homes"][id]=owner
	elif owner>=0:
		world.household_economy["property"][id]=owner
	return {"ok":true,"building_id":id}


# 读档校验：室内外地形可在审批时重验，档案先核验字段、权限与重叠。
static func restore(world: RefCounted, raw: Variant) -> bool:
	if not raw is Array or raw.size()>100:
		return false
	for item: Variant in raw:
		if not item is Dictionary or item.size()!=6 or not item.get("kind") is String or not item.get("large") is bool or not item.get("cell") is Array or item["cell"].size()!=2:
			return false
		if not Book._integer(item.get("owner"),-2,world.households.size()-1) or not Book._integer(item.get("level"),1,4 if item["kind"]=="b_manor" else 1) or not Book._integer(item.get("day"),1,world.current_day()):
			return false
		var owner: int = int(item["owner"])
		var definition: Resource = Catalog.for_construction(item["kind"],item["large"])
		if definition==null:
			return false
		var kind: String = item["kind"]
		if (owner==-2 and kind!="b_market") or (owner==-1 and (not definition.buildable or kind in ["b_farm","b_fishery"])) or (owner>=0 and not world.Education.TYPES.has(kind) and kind not in ["b_house","b_manor","b_tavern","b_bakery","b_restaurant","b_inn"]):
			return false
		var limit: int = Build.Placement.Grid.WORLD_LIMIT
		if not Book._integer(item["cell"][0],-limit,limit) or not Book._integer(item["cell"][1],-limit,limit):
			return false
		var at := Vector2i(item["cell"][0],item["cell"][1])
		if not Build.Placement.check(at,definition.footprint,world.occupied_cells())["ok"]:
			return false
		world.building_permits.append({"kind":kind,"cell":[at.x,at.y],"large":item["large"],"owner":owner,"level":int(item["level"]),"day":int(item["day"])})
	return true
