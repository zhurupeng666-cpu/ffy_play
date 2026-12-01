## 文件用途：处理皇家木石销售、居民自建、道路工程招标和店铺入股。
extends RefCounted

const Labor = preload("res://scripts/road_labor.gd")
const Market = preload("res://scripts/district_market.gd")
const Catalog = Market.Catalog
const Streets = Market.Streets
const Place = Market.Placement
const Capital = Streets.Capital
const Grid = Capital.Grid
const WOOD_PRICE: int = 2
const STONE_PRICE: int = 3
const ROAD_BUDGET: int = 42
const MAX_SHARE: int = 100
const PROFIT_DAYS: int = 7
const HISTORY_LIMIT: int = 1024
const ROAD_STOCK := Vector2i(3,6)
const ELIGIBLE_SHOPS: Array[String] = ["b_restaurant","b_inn"]


# 初始账本：订单、产权与累计交易分开保存。
static func initial() -> Dictionary:
	return {"roads":[],"tenders":[],"homes":{},"shares":{},"profits":{},"wood":0,"stone":0,"sales":0,"dividends":0,"paid":0}


# 标准售价：所有私人项目用同一价目。
static func price(wood: int, stone: int) -> int:
	return wood * WOOD_PRICE + stone * STONE_PRICE


# 材料交易：完整检查前不调整任何一方账目。
static func buy(world: RefCounted, family: Dictionary, wood: int, stone: int) -> bool:
	var due: int = price(wood,stone)
	if wood < 0 or stone < 0 or family["cash"] < due or world.resources["wood"] < wood or world.resources["stone"] < stone:
		return false
	if world.resources["gold"] > 1000000000 - due:
		return false
	family["cash"] -= due
	family["income"] -= due
	world.resources["wood"] -= wood
	world.resources["stone"] -= stone
	world.resources["gold"] += due
	world.royal_works["wood"] += wood
	world.royal_works["stone"] += stone
	world.royal_works["sales"] += due
	return true


# 发标：占地与最高预算一起登记，重复点击无法重复占用或扣款。
static func publish(world: RefCounted, cell: Vector2i) -> Dictionary:
	var definition: Resource = Catalog.for_construction("b_road",true)
	var check: Dictionary = Place.check_building(cell,definition,world.occupied_cells(),true)
	if not check["ok"]:
		return check
	var roads: Array = world.royal_works["roads"]
	if roads.size() >= 64 or world.buildings.size()+pending_slots(world) >= 256 or world.resources["gold"] < ROAD_BUDGET:
		return {"ok":false,"reason":"工程名额或皇家招标预算不足"}
	world.resources["gold"] -= ROAD_BUDGET
	roads.append({"cell":[cell.x,cell.y],"posted":world.last_settled_day,"owner":-1,"due":0,"bid":0,"stock":false})
	world.post_report("工程","道路招标发布","路段 (%d,%d)，预留预算 %d 金。" % [cell.x,cell.y,ROAD_BUDGET])
	return {"ok":true}


# 预留格：防止其他工地在投标或施工期间覆盖道路。
static func reserved(roads: Array) -> Dictionary:
	var taken: Dictionary = {}
	for order: Dictionary in roads:
		var cell := Vector2i(order["cell"][0],order["cell"][1])
		for tile: Vector2i in Place.footprint_cells(cell,Vector2i(3,3)):
			taken[tile] = "road-contract"
	return taken


# 道路工地：工程单以坐标绑定自己的实例，占地和预算不会重复计数。
static func road_site(world: RefCounted, coordinate: Array) -> Dictionary:
	for record: Dictionary in world.buildings:
		if record["def_id"]=="b_road" and record["state"]=="constructing" and record["cell"]==coordinate:
			return record
	return {}


# 工程占位：已经落地的工地计入建筑数，未落地的招标单单独预留容量。
static func pending_slots(world: RefCounted) -> int:
	var count: int = 0
	for order: Dictionary in world.royal_works["roads"]:
		count+=int(road_site(world,order["cell"]).is_empty())
	return count


# 工程工班：每一步之后即时验收，备料补足后的旧工程也不必等下一次日结。
static func advance_contracts(world: RefCounted) -> void:
	for order: Dictionary in world.royal_works["roads"].duplicate():
		if order["owner"]<0 or world.households[order["owner"]]["adults"]==0:
			continue
		var road: Dictionary = road_site(world,order["cell"])
		if not Labor.working(world,order) and (road.is_empty() or road["work_done"]<road["work_required"]-1):
			continue
		if road.is_empty():
			if world.next_building_id>=1000000 or world.buildings.size()>=256:
				continue
			var at := Vector2i(order["cell"][0],order["cell"][1])
			Market.found(world,at,Catalog.for_construction("b_road",true),world.DAY_TICKS)
			road=world.buildings.back()
			world.post_report("工程","道路招工开工","%s在 (%d,%d) 招齐 %d 名工人，工班开工。" % [world.household_name(order["owner"]),at.x,at.y,Labor.count(order)])
		if road["work_done"]>=road["work_required"]-1:
			_accept(world,order,road)
		else:
			road["work_done"]=mini(road["work_required"]-1,road["work_done"]+maxi(1,Labor.count(order)/2))


# 工程账：中标预留木石；验收一次结清工程款、材料费和剩余预算。
static func _accept(world: RefCounted, order: Dictionary, road: Dictionary) -> void:
	var amount: int = order["bid"]
	var refund: int = ROAD_BUDGET-amount
	var materials: int = price(ROAD_STOCK.x,ROAD_STOCK.y)
	if not _blocking_reason(world,order).is_empty():
		return
	if not order.get("stock",false):
		_reserve_stock(world)
	var family: Dictionary = world.household_economy["families"][order["owner"]]
	family["cash"]=mini(family["cash"]+amount-materials,1000000)
	family["income"]+=amount-materials
	world.royal_works["wood"]+=ROAD_STOCK.x
	world.royal_works["stone"]+=ROAD_STOCK.y
	world.royal_works["sales"]+=materials
	world.royal_works["paid"]+=amount
	world.resources["gold"]+=refund+materials
	road["work_done"]=road["work_required"]
	road["state"]="ready"
	for entry: Dictionary in world.royal_works["tenders"]:
		if entry["finished"]==0 and entry["cell"]==order["cell"] and entry["owner"]==order["owner"]:
			entry["finished"]=world.current_day()
			break
	if order.has("hire") and order["hire"]["paid_day"]>0:
		for key: String in order["hire"]["crew"]:
			world.completed_road_shifts[key]=int(world.completed_road_shifts.get(key,0))+int(order["hire"]["crew"][key])
	world.royal_works["roads"].erase(order)
	world.post_report("工程","道路完工验收","%s完成 (%d,%d) 路段，已支付工程款 %d 金。" % [world.household_name(order["owner"]),order["cell"][0],order["cell"][1],amount])


# 备料查询：在签约与旧工地验收时共用同一标准。
static func _has_stock(world: RefCounted) -> bool:
	return world.resources["wood"]>=ROAD_STOCK.x and world.resources["stone"]>=ROAD_STOCK.y


# 锁定实物：动工后木石已归工程使用，完工记账时无需再次购买。
static func _reserve_stock(world: RefCounted) -> void:
	world.resources["wood"]-=ROAD_STOCK.x
	world.resources["stone"]-=ROAD_STOCK.y


# 卡点说明：旧工地材料不足或库存上限阻挡时明确告知玩家。
static func _blocking_reason(world: RefCounted, order: Dictionary) -> String:
	if not order.get("stock",false) and not _has_stock(world):
		return "待补木材或石材"
	if rights_blocked(world,ROAD_BUDGET-order["bid"],price(ROAD_STOCK.x,ROAD_STOCK.y)):
		return "国库已满，待结款"
	return ""


# 状态查询：待投标、待备料、施工及验收状态供账页、地图和详情共用。
static func road_status(world: RefCounted, order: Dictionary) -> String:
	if order["owner"]>=0 and world.households[order["owner"]]["adults"]==0:
		return "待承建人交接"
	if order["owner"]<0:
		return "待投标" if _has_stock(world) else "待备料后发包"
	var road: Dictionary = road_site(world,order["cell"])
	if not road.is_empty() and road["work_done"]>=road["work_required"]-1:
		var reason: String = _blocking_reason(world,order)
		return reason if not reason.is_empty() else "待验收"
	if order.has("hire"):
		var terms: Dictionary = order["hire"]
		if terms["alerted"] and world.current_day()>terms["deadline"] and road.is_empty():
			return "招工逾期"
		if not Labor.working(world,order):
			if Labor.wage_ceiling(world,order)<Labor.MAX_WAGE and world.current_day()-order["due"]+Labor.START_WAGE>Labor.wage_ceiling(world,order):
				return "旧合同工钱已达上限 · 待招工 %d/%d" % [Labor.count(order),Labor.MINIMUM]
			return "%s %d/%d · 工钱%d金/日" % ["待招工" if road.is_empty() else "待复工",Labor.count(order),Labor.MINIMUM,terms["wage"]]
		return "施工中 · %d人" % Labor.count(order)
	return "施工中"


# 工程定位：同一坐标只能有一个承包工地，可供建筑详情反查。
static func order_at(world: RefCounted, cell: Array) -> Dictionary:
	for order: Dictionary in world.royal_works["roads"]:
		if order["cell"]==cell:
			return order
	return {}


# 施工识别：既有路单优先处理，普通道路施工仍遵循常规规则。
static func is_contract(world: RefCounted, building: Dictionary) -> bool:
	if building["def_id"]!="b_road":
		return false
	for order: Dictionary in world.royal_works["roads"]:
		if order["owner"]>=0 and order["cell"]==building["cell"]:
			return true
	return false


# 工程日结：选择合资格的最低报价，缺材料时留在待发包队列。
static func settle(world: RefCounted) -> void:
	var day: int = world.last_settled_day
	var active: Dictionary = {}
	for order: Dictionary in world.royal_works["roads"]:
		if order["owner"]>=0:
			active[order["owner"]]=true
	for order: Dictionary in world.royal_works["roads"]:
		if order["owner"]<0 and day>order["posted"] and _has_stock(world):
			_award(world,order,active,day)
	Labor.hire(world)
	_build_home(world,day)


# 逾期处置：玩家可以延长招工或保留预算重新发标，未开工的人手与木石归还。
static func resolve_shortage(world: RefCounted, order: Dictionary, rebid: bool) -> String:
	if not world.royal_works["roads"].has(order) or not order.has("hire") or not order["hire"]["alerted"] or not road_site(world,order["cell"]).is_empty():
		return "当前工程还不能办理这项处置"
	var point: Array = order["cell"]
	if not rebid:
		order["hire"]["deadline"]=world.current_day()+2
		order["hire"]["alerted"]=false
		world.post_report("工程","道路招工延期","(%d,%d) 延长招工两日。" % point)
		return ""
	if order["stock"] and (world.resources["wood"]>1000000000-ROAD_STOCK.x or world.resources["stone"]>1000000000-ROAD_STOCK.y):
		return "库存已满，暂不能退回备料"
	if order["stock"]:
		world.resources["wood"]+=ROAD_STOCK.x
		world.resources["stone"]+=ROAD_STOCK.y
	for entry: Dictionary in world.royal_works["tenders"]:
		if entry["cell"]==point and entry["owner"]==order["owner"] and entry["finished"]==0:
			entry["finished"]=-1
			break
	order["owner"]=-1
	order["bid"]=0
	order["due"]=0
	order["stock"]=false
	order["posted"]=world.last_settled_day
	order.erase("hire")
	world.post_report("工程","道路重新招标","(%d,%d) 重新招标，预算继续预留。" % point)
	return ""


# 合同交接：关闭原中标记录，保留工地、材料和预算，新承建人次日重新招工。
static func transfer_contract(world: RefCounted,cell: Array,former: int,successor: int) -> bool:
	var order: Dictionary = order_at(world,cell)
	if order.is_empty() or order["owner"]!=former:
		return false
	for entry: Dictionary in world.royal_works["tenders"]:
		if entry["cell"]==cell and entry["owner"]==former and entry["finished"]==0:
			entry["finished"]=-1
			break
	order["owner"]=successor
	order["hire"]=Labor.blank()
	order["hire"]["deadline"]=world.current_day()+2
	_remember(world,successor,cell,world.current_day(),order["bid"],0)
	return true


# 资金保护：材料收入及未用预算都须可完整入账。
static func rights_blocked(world: RefCounted, refund: int, materials: int) -> bool:
	return world.resources["gold"] > 1000000000 - refund - materials


# 投标：家资、商业地产及成人资格设置门槛，同户同时承建一项。
static func _award(world: RefCounted, order: Dictionary, active: Dictionary, day: int) -> void:
	var best: int = ROAD_BUDGET+1
	var best_score: int = 1000000
	var estimate: int = 0
	var available: int = world.idle_workers()
	var material_cost: int = price(ROAD_STOCK.x,ROAD_STOCK.y)
	var owner: int = -1
	var assets: Dictionary = world.household_economy["property"]
	var merchants: Dictionary = {}
	for building: Dictionary in world.buildings:
		if building["def_id"] in ["b_tavern","b_bakery","b_restaurant","b_inn","b_manor"] and building["state"] == "ready" and assets.has(building["id"]):
			merchants[assets[building["id"]]] = true
	for index: int in range(world.households.size()):
		if active.has(index) or world.households[index]["adults"] < 1:
			continue
		var family: Dictionary = world.household_economy["families"][index]
		if family["cash"] + family["land"]*14 + (85 if merchants.has(index) else 0) < 240:
			continue
		var floor_bid: int = material_cost+Labor.MINIMUM*Labor.MAX_WAGE
		var offer: int = floor_bid+posmod(hash(Vector3i(world.household_economy["seed"],order["posted"],index)),ROAD_BUDGET-floor_bid+1)
		var time: int = Labor.estimate(family["cash"],available,offer-material_cost)
		var score: int = offer+time*3
		if score<best_score or (score==best_score and offer<best):
			best_score=score
			estimate=time
			best=offer
			owner=index
	if owner>=0 and world.next_building_id<1000000 and world.buildings.size()<256:
		_reserve_stock(world)
		order["stock"]=true
		order["owner"] = owner
		order["bid"] = best
		order["due"] = day+1
		active[owner] = true
		order["hire"]=Labor.blank()
		order["hire"]["deadline"]=world.current_day()+2
		_remember(world,owner,order["cell"],world.current_day(),best,0)
		world.post_report("工程","道路工程中标","%s以 %d 金中标 (%d,%d)，按报价和预计工期择优，估计 %.1f 日，至少招齐2人才开工。" % [world.household_name(owner),best,order["cell"][0],order["cell"][1],estimate*0.5])


# 中标奏报：统一实时中标和旧档缺失记录的文本格式。
static func _report_award(world: RefCounted, owner: int, cell: Array, bid: int) -> void:
	world.post_report("工程","道路工程中标","%s以 %d 金中标 (%d,%d)，等待民间招工，至少2人才能开工。" % [world.household_name(owner),bid,cell[0],cell[1]])


# 承建户档案：业主索引不随户名变化，独立于有长度限制的普通奏章。
static func _remember(world: RefCounted, owner: int, cell: Array, day: int, bid: int, finished: int) -> void:
	var history: Array = world.royal_works["tenders"]
	history.append({"owner":owner,"cell":cell.duplicate(),"day":day,"bid":bid,"finished":finished})
	if history.size()>HISTORY_LIMIT:
		for index: int in range(history.size()):
			if history[index]["finished"]!=0:
				history.remove_at(index)
				break


# 旧档迁移：在履约单中恢复当前承建户，再用留存奏报补录无法从实物推导的旧工程。
static func recover_history(world: RefCounted) -> void:
	var match_award := RegEx.create_from_string("^(.+)以 (\\d+) 金中标 \\((-?\\d+),(-?\\d+)\\)")
	var match_finish := RegEx.create_from_string("^(.+)完成 \\((-?\\d+),(-?\\d+)\\) 路段，已支付工程款 (\\d+)")
	var residents: Dictionary = {}
	for index: int in range(world.households.size()):
		var name: String = world.household_name(index)
		residents[name]=index if not residents.has(name) else -1
	for item: Dictionary in world.chancery["items"]:
		if item["title"]=="道路工程中标":
			var award: RegExMatch = match_award.search(item["detail"])
			if award!=null and residents.get(award.get_string(1),-1)>=0:
				_remember(world,residents[award.get_string(1)],[award.get_string(3).to_int(),award.get_string(4).to_int()],item["day"],award.get_string(2).to_int(),-1)
		elif item["title"]=="道路完工验收":
			var receipt: RegExMatch = match_finish.search(item["detail"])
			if receipt==null or residents.get(receipt.get_string(1),-1)<0:
				continue
			var history: Array = world.royal_works["tenders"]
			for index: int in range(history.size()-1,-1,-1):
				var entry: Dictionary = history[index]
				if entry["owner"]==residents[receipt.get_string(1)] and entry["cell"]==[receipt.get_string(2).to_int(),receipt.get_string(3).to_int()] and entry["finished"]<0:
					entry["finished"]=item["day"]
					break
	for order: Dictionary in world.royal_works["roads"]:
		if order["owner"]<0:
			continue
		var known: bool = false
		for entry: Dictionary in world.royal_works["tenders"]:
			if entry["owner"]==order["owner"] and entry["cell"]==order["cell"] and entry["day"]==order["due"] and entry["finished"]<0:
				entry["finished"]=0
				known=true
				break
		if not known:
			_remember(world,order["owner"],order["cell"],mini(order["due"],world.current_day()),order["bid"],0)
			_report_award(world,order["owner"],order["cell"],order["bid"])



# 民居自建：住房压力触发，按日轮换家庭并靠近现有住区找临街地。
static func _build_home(world: RefCounted,day: int) -> void:
	if world.housing_capacity()-world.population >= 12 or world.buildings.size()+world.Works.pending_slots(world) >= 256 or world.next_building_id >= 1000000:
		return
	var families: Array = world.household_economy["families"]
	var owners: Array = world.royal_works["homes"].values()
	for item: Dictionary in world.building_permits:
		if item["kind"]=="b_house" and item["owner"]>=0:
			return
	for record: Dictionary in world.buildings:
		if record["state"]=="constructing" and world.royal_works["homes"].has(record["id"]):
			return
	var chosen: int = -1
	for offset: int in range(families.size()):
		var index: int = (day+offset)%families.size()
		if index not in owners and families[index]["cash"] >= 44 and world.households[index]["adults"] > 0:
			chosen = index
			break
	if chosen < 0:
		return
	var ways: Dictionary = Streets.network(world.buildings,true)
	var candidates: Array = ways.keys()
	candidates.sort_custom(func(a:Vector2i,b:Vector2i)->bool:
		var hub := Vector2i(7,7)
		var left: int = a.distance_squared_to(hub)
		var right: int = b.distance_squared_to(hub)
		return left < right if left != right else a < b)
	var blocked: Dictionary = world.occupied_cells()
	for road: Vector2i in candidates:
		for side: Vector2i in Streets.SIDES:
			var cell: Vector2i = road + side*(2 if side.x<0 or side.y<0 else 1)
			if not Capital.OUTER.encloses(Rect2i(cell,Vector2i(2,2))) or not Place.check_building(cell,Catalog.HOUSE,blocked,true)["ok"]:
				continue
			var front: int = Streets.direction(cell,Vector2i(2,2),ways)
			if front>=0 and world.Permits.submit(world,"b_house",cell,false,chosen):
				return



# 估值模块：重置价加二十天的近期平均净利，最近七次结算用于平滑波动。
static func quote(world: RefCounted, id: String) -> Dictionary:
	var owner: int = world.household_economy.get("property", {}).get(id,-1)
	if owner < 0:
		return {}
	for record: Dictionary in world.buildings:
		if record["id"] != id or record["state"] != "ready" or record["def_id"] not in ELIGIBLE_SHOPS:
			continue
		var history: Array = world.royal_works["profits"].get(id,[])
		var average: float = 0.0
		for profit: int in history:
			average += profit
		if not history.is_empty():
			average /= history.size()
		var span: Vector2i = Catalog.footprint(record)
		var underlying: int = 95 + price(12,6) + (span.x*span.y-9)*4
		var value: int = maxi(underlying,roundi(underlying+average*20.0))
		return {"value":value,"latest":0 if history.is_empty() else history.back(),"average":average,
			"days":history.size(),"share":world.royal_works["shares"].get(id,0),"owner":owner}
	return {}


# 转让模块：按当期市值购买整数百分点，收购补足至百分之百，个别取整使用累计价差。
static func share_price(value: int, held: int, points: int) -> int:
	return ceili(value*(held+points)/100.0)-ceili(value*held/100.0)


# 交易模块：用确认前的股比和市值防止过期报价，购款付给出售方。
static func invest(world: RefCounted, id: String, points: int, expected: Dictionary) -> bool:
	var offer: Dictionary = quote(world,id)
	if offer.is_empty() or offer != expected or world.households[offer["owner"]]["adults"]==0 or points < 1 or offer["share"]+points > MAX_SHARE:
		return false
	var due: int = share_price(offer["value"],offer["share"],points)
	var family: Dictionary = world.household_economy["families"][offer["owner"]]
	if world.resources["gold"] < due or family["cash"] > 1000000-due:
		return false
	world.resources["gold"] -= due
	family["cash"] += due
	world.royal_works["shares"][id] = offer["share"]+points
	world.post_report("财务","商铺股权成交","向%s支付 %d 金，取得 %d%% 股份，现持股 %d%%。" % [world.household_name(offer["owner"]),due,points,offer["share"]+points])
	return true


# 营业模块：记录全店税后净利，再按持股划拨分红，原经营者继续经营。
static func distribute(world: RefCounted, shop_id: String, net_profit: int) -> int:
	var books: Dictionary = world.royal_works["profits"]
	if not books.has(shop_id):
		books[shop_id] = []
	var history: Array = books[shop_id]
	history.append(net_profit)
	if history.size() > PROFIT_DAYS:
		history.pop_front()
	var share: int = world.royal_works["shares"].get(shop_id,0)
	var paid: int = mini(1000000000-world.resources["gold"],floori(maxi(0,net_profit)*share/100.0))
	world.resources["gold"] += paid
	world.royal_works["dividends"] += paid
	return paid


# 恢复模块：核验产权、工程时间与地块，保证旧档和坏档都可安全判断。
static func restore(world: RefCounted, raw: Variant, modern: bool, contract_history: bool = false, hire_enabled: bool = false) -> bool:
	if not raw is Dictionary or raw.size()!=(10 if contract_history else (9 if modern else 8)):
		return false
	var loaded: Dictionary = initial()
	for label: String in ["wood","stone","sales","dividends","paid"]:
		if not _integer(raw.get(label),0,1000000000000):
			return false
		loaded[label]=int(raw[label])
	var records: Dictionary = {}
	for record: Dictionary in world.buildings:
		records[record["id"]]=record
	for key: String in ["homes","shares"]:
		if not raw.get(key) is Dictionary:
			return false
		for id: Variant in raw[key]:
			if not records.has(id):
				return false
			var kind: String = records[id]["def_id"]
			var value: Variant = raw[key][id]
			if key == "homes" and (kind!="b_house" or not _integer(value,0,world.households.size()-1)):
				return false
			if key == "shares" and (kind not in ELIGIBLE_SHOPS or not world.household_economy["property"].has(id) or not _integer(value,1 if modern else 10,MAX_SHARE if modern else 50) or (not modern and int(value)%10!=0)):
				return false
			loaded[key][id]=int(value)
	if modern:
		if not raw.get("profits") is Dictionary:
			return false
		for id: Variant in raw["profits"]:
			var history: Variant = raw["profits"][id]
			if not records.has(id) or records[id]["def_id"] not in ELIGIBLE_SHOPS or not world.household_economy["property"].has(id) or not history is Array or history.is_empty() or history.size()>PROFIT_DAYS:
				return false
			var entries: Array[int] = []
			for amount: Variant in history:
				if not _integer(amount,-1000,1000):
					return false
				entries.append(int(amount))
			loaded["profits"][id]=entries
	if not raw.get("roads") is Array or raw["roads"].size()>64:
		return false
	var occupied: Dictionary = world.occupied_cells()
	for order: Variant in raw["roads"]:
		if not order is Dictionary or order.size()!=(7 if hire_enabled and order.has("hire") else (6 if contract_history else 5)) or not order.get("cell") is Array or order["cell"].size()!=2:
			return false
		if not _integer(order["cell"][0],-Grid.WORLD_LIMIT,Grid.WORLD_LIMIT) or not _integer(order["cell"][1],-Grid.WORLD_LIMIT,Grid.WORLD_LIMIT):
			return false
		if not _integer(order.get("owner"),-1,world.households.size()-1) or not _integer(order.get("posted"),0,world.last_settled_day):
			return false
		if not _integer(order.get("due"),0,world.last_settled_day+1) or not _integer(order.get("bid"),0,ROAD_BUDGET):
			return false
		if (order["owner"]<0 and (order["bid"]!=0 or order["due"]!=0)) or (order["owner"]>=0 and (order["bid"]<30 or order["due"]<=order["posted"])):
			return false
		if contract_history and (not order.get("stock") is bool or (order["stock"] and order["owner"]<0)):
			return false
		var cell := Vector2i(int(order["cell"][0]),int(order["cell"][1]))
		var contract: Dictionary = road_site(world,[cell.x,cell.y])
		if not contract.is_empty():
			if order["owner"]<0 or not contract.get("large",false) or contract["work_required"]!=world.DAY_TICKS:
				return false
			for tile: Vector2i in Place.footprint_cells(cell,Vector2i(3,3)):
				if occupied.get(tile)==contract["id"]:
					occupied.erase(tile)
		if not Place.check_building(cell,Catalog.for_construction("b_road",true),occupied,true,false)["ok"]:
			return false
		var normalized: Dictionary = {"cell":[cell.x,cell.y],"posted":int(order["posted"]),"owner":int(order["owner"]),"due":int(order["due"]),"bid":int(order["bid"]),"stock":bool(order.get("stock",false))}
		if hire_enabled and order.has("hire"):
			var hire: Variant = Labor.restore(world,order["hire"])
			if hire==null or order["owner"]<0:
				return false
			normalized["hire"]=hire
		loaded["roads"].append(normalized)
		occupied.merge(reserved([normalized]))
	if contract_history:
		if not raw.get("tenders") is Array or raw["tenders"].size()>HISTORY_LIMIT:
			return false
		var unresolved: Dictionary = {}
		for entry: Variant in raw["tenders"]:
			if not entry is Dictionary or entry.size()!=5 or not entry.get("cell") is Array or entry["cell"].size()!=2:
				return false
			if not _integer(entry.get("owner"),0,world.households.size()-1) or not _integer(entry.get("day"),1,world.current_day()) or not _integer(entry.get("bid"),30,ROAD_BUDGET) or not _integer(entry.get("finished"),-1,world.current_day()):
				return false
			if not _integer(entry["cell"][0],-Grid.WORLD_LIMIT,Grid.WORLD_LIMIT) or not _integer(entry["cell"][1],-Grid.WORLD_LIMIT,Grid.WORLD_LIMIT) or (entry["finished"]>0 and entry["finished"]<entry["day"]):
				return false
			var point := Vector2i(int(entry["cell"][0]),int(entry["cell"][1]))
			if entry["finished"]==0:
				if unresolved.has(point):
					return false
				unresolved[point]=[int(entry["owner"]),int(entry["bid"])]
			loaded["tenders"].append({"owner":int(entry["owner"]),"cell":[point.x,point.y],"day":int(entry["day"]),"bid":int(entry["bid"]),"finished":int(entry["finished"])})
		for order: Dictionary in loaded["roads"]:
			if order["owner"]<0:
				continue
			var point := Vector2i(order["cell"][0],order["cell"][1])
			if unresolved.get(point,[])!=[order["owner"],order["bid"]]:
				return false
			unresolved.erase(point)
		if not unresolved.is_empty():
			return false
	world.royal_works = loaded
	var contracted: Dictionary = Labor.assigned(world)
	for owner: int in contracted:
		if contracted[owner]>world.households[owner]["adults"]:
			return false
	return world.buildings.size()+pending_slots(world)<=256


# 数值模块：拒绝不完整字段，统一 JSON 整数。
static func _integer(value: Variant, minimum: int, maximum: int) -> bool:
	return typeof(value) in [TYPE_INT,TYPE_FLOAT] and value==floor(float(value)) and value>=minimum and value<=maximum
