## 文件用途：验证居民私产迁移、雇工、商税、任命与存档重放。
extends SceneTree

const State = preload("res://scripts/world_state.gd")
const Economy = preload("res://scripts/household_economy.gd")
const Build = preload("res://scripts/construction_service.gd")
const Catalog = preload("res://scripts/building_catalog.gd")
const Market = preload("res://scripts/district_market.gd")
const Removal = preload("res://scripts/removal_service.gd")
const Clock = preload("res://scripts/strategic_clock.gd")
const Army = preload("res://scripts/army_service.gd")
const Legions = preload("res://scripts/legion_service.gd")
var failed: bool = false


# 启动模块：先等待游戏树初始化再执行测试。
func _initialize() -> void:
	call_deferred("_run")


# 断言模块：每项失败保留原因并返回非零退出码。
func _check(ok: bool, message: String) -> void:
	if not ok:
		failed = true
		push_error(message)


# 迁移和经济验收：从旧版设施进入新版户籍，明确私产和官府的分工。
func _run() -> void:
	var world: RefCounted = State.new()
	world.resources = {"wood": 5000, "stone": 1000, "gold": 5000, "food": 2000}
	_build(world, "b_farm", Vector2i(16, 3), true)
	_build(world, "b_fishery", Vector2i(8, 71), false)
	_build(world, "b_barracks", Vector2i(28, 3), true)
	_check(world.assign_producers("building_000002", 1), "旧版农场岗位样本失败")
	var old: RefCounted = State.from_snapshot(world.snapshot())
	_check(old != null, "旧版经济档无法校验")
	if old == null:
		quit(1)
		return
	Economy.activate(old, 71287)
	var economy: Dictionary = old.household_economy
	var families: Array = economy["families"]
	_check(families.size() == old.households.size() and economy["property"].size() == 2, "迁移丢失户籍或资产归属")
	_check(old.buildings[1]["workers"] == 0 and old.buildings[2]["state"] == "constructing", "迁移未解除官营岗位或丢失私人工地")
	_check(not old.assign_producers("building_000002", 1) and not old.assign_estate_producers("building_000002", 1) and not Removal.quote(old, "building_000002")["ok"], "私产还能被官府派工或拆除")
	_check(Build.execute(old, "b_farm", Vector2i(23, 3), "deny-farm")["code"] == "RESIDENT_PROPERTY", "新版仍允许建官营农场")
	for index: int in range(families.size()):
		families[index]["land"] = 0
		families[index]["cash"] = 10
	families[0]["land"] = 21
	families[0]["cash"] = 600
	families[0]["civil"] = 90
	families[1]["cash"] = 550
	families[1]["marshal"] = 90
	var shop: String = Market.found(old, Vector2i(41, 2), Catalog.TAVERN)
	economy["property"][shop] = families.size() - 1
	_check(Economy.appoint(old, 0, false) and Economy.tax_bonus(old) == 10, "税务官未按文才生效")
	_check(not Economy.appoint(old, 2, false) and not Economy.appoint(old, 1, true), "任命绕过家资或驻军校验")
	var recruits: Dictionary = Army.recruit(old, "building_000004", "civil-troop")
	_check(recruits["ok"], "征兵样本失败")
	old.paused = false
	Clock.new(old).advance(State.DAY_TICKS)
	var legion: Dictionary = Legions.create(old, "civil-legion")
	_check(legion["ok"] and Legions.set_count(old, legion["legion_id"], recruits.get("troop_id", ""), 2)["ok"], "军团样本失败")
	_check(not Economy.appoint(old, 0, true, legion["legion_id"]) and Economy.appoint(old, 1, true, legion["legion_id"]), "武将任命或同户兼任规则错误")
	_check(old.effective_battle_morale(legion["legion_id"]) > old.army_morale and old.effective_battle_morale("other") == old.army_morale, "指挥加成影响了其他军团")
	var fiscal: Dictionary = economy["report"]
	_check(fiscal["tax_grain"] > 0 and fiscal["fish"] > 0 and fiscal["shop_tax"] > 0 and fiscal["hires"] > 0, "税粮、渔获、直营店铺或雇工未结算 %s" % fiscal)
	_check(old.last_food_ledger["by_source"]["tax_grain"] == fiscal["tax_grain"] and old.last_civic_ledger.get("shop_gold", {}).get("income", -1) == fiscal["shop_tax"], "私产税未进入官府账本")
	var snapshot: Dictionary = old.snapshot()
	var replay: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(snapshot)))
	_check(replay != null and replay.snapshot() == snapshot, "新版户籍快照或账本恢复失败")
	if replay != null:
		Clock.new(old).advance(3 * State.DAY_TICKS)
		Clock.new(replay).advance(3 * State.DAY_TICKS)
		_check(replay.snapshot() == old.snapshot(), "读档后居民随机生产不可重放")
	_check(Legions.dissolve(old, legion["legion_id"])["ok"] and economy["general"] == -1, "解散军团后留下悬空武将")
	_check_investment()
	_check_local_market()
	_check_shop_supplies()
	_check_player_view()
	_check_royal_works()
	_check_road_hiring()
	_check_civic_repairs()
	_check_manor_permits()
	_check_legacy_road_acceptance()
	_check_rural_migration()
	_check_reclamation()
	_check_register()
	if not failed:
		print("HOUSEHOLD_PASS: migration, property, farming, fishing, paid labor, shop tax, appointment, deterministic save and UI")
	quit(1 if failed else 0)


# 建造夹具：使用正式建设和回执，测试需要时直接完成指定施工。
func _build(world: RefCounted, kind: String, cell: Vector2i, complete: bool) -> void:
	var result: Dictionary = Build.execute(world, kind, cell, "household-" + kind)
	_check(result["ok"], "夹具建造失败 " + kind)
	if result["ok"] and complete:
		var building: Dictionary = world.buildings.back()
		building["state"] = "ready"
		building["work_done"] = building["work_required"]


# 自营验收：有临街市场和足够家资时，居民投资并在随后日结缴纳营业税。
func _check_investment() -> void:
	var world: RefCounted = State.new()
	Economy.activate(world, 91715)
	for family: Dictionary in world.household_economy["families"]:
		family["cash"] = 420
	for x: int in range(20, 45):
		var point := Vector2i(x, 0)
		var command: Dictionary = Build.execute(world, "b_road", point, "road-%d" % x)
		if not command["ok"]:
			_check(false, "连通商街样本失败")
			return
		var street: Dictionary = world.buildings.back()
		street["state"] = "ready"
		street["work_done"] = street["work_required"]
	Market.found(world, Vector2i(30, 1), Catalog.MARKET)
	var shop_days: int = 0
	world.paused = false
	var clock: RefCounted = Clock.new(world)
	for day: int in range(20):
		clock.advance(State.DAY_TICKS)
		if world.household_economy["report"]["shop_tax"] > 0:
			shop_days += 1
	var shops: int = 0
	var manors: int = 0
	for building: Dictionary in world.buildings:
		if building["def_id"] in Economy.SHOPS:
			shops += 1
			_check(Economy.owns(world, building["id"]), "自营店铺没有户主")
		if building["def_id"] == "b_manor":
			manors += 1
	_check(shops > 0 and shops <= 4 and shop_days > 0 and manors > 0, "商街未按需求开店、缴税或营建府邸 %s" % [Vector3i(shops, shop_days, manors)])
	_check(State.from_snapshot(world.snapshot()) != null, "长期自营后存档无法恢复")


# 粮市验收：隔夜余粮可交易，短缺抬价，买卖双方以同一金额入账。
func _check_local_market() -> void:
	var world: RefCounted = State.new()
	Economy.activate(world, 91715)
	world.capital_layout = true
	var families: Array = world.household_economy["families"]
	families[0]["cash"] = 40
	families[1]["cash"] = 40
	var jobs: Array[Dictionary] = [{"id":0,"grain":12,"due":0},{"id":1,"grain":0,"due":1}]
	var relief: Dictionary = {"relief":0}
	Economy._trade(world, jobs, relief)
	_check(world.market_price==1 and world.market_volume==1 and world.pantry=={"0":11}, "充足供给未形成有效交易和库存")
	var snapshot: Dictionary = world.snapshot()
	var loaded: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(snapshot)))
	_check(loaded!=null and loaded.pantry=={"0":11} and loaded.market_price==1 and loaded.market_volume==1, "粮市和库存不能从存档恢复")
	snapshot["version"] = 38
	snapshot.erase("local_market")
	var legacy: RefCounted = State.from_snapshot(snapshot)
	_check(legacy!=null and legacy.pantry.is_empty() and legacy.market_price==1, "旧存档没有初始化粮市")
	jobs = [{"id":0,"grain":0,"due":8},{"id":1,"grain":0,"due":8}]
	Economy._trade(world, jobs, relief)
	_check(world.market_price==3 and world.market_volume==3 and relief["relief"]==5 and world.pantry.is_empty(), "粮食短缺未按供需和库存结算")
	_check(families[0]["cash"]==50 and families[1]["cash"]==30, "粮食交易金币没有在买卖双方之间守恒")


# 进货验收：口粮先成交，商户只买真实余粮，库存成本随使用结转。
func _check_shop_supplies() -> void:
	var world: RefCounted = State.new()
	Economy.activate(world, 91715)
	world.capital_layout = true
	var shop: String = Market.found(world,Vector2i(16,12),Catalog.INN)
	world.household_economy["property"][shop] = 2
	var families: Array = world.household_economy["families"]
	for index: int in range(3):
		families[index]["cash"] = 40
	var relief: Dictionary = {"relief":0}
	var jobs: Array[Dictionary] = [{"id":0,"grain":5,"due":0},{"id":1,"grain":0,"due":3},{"id":2,"grain":0,"due":0,"shop_id":shop}]
	Economy._trade(world,jobs,relief)
	_check(relief["relief"]==0 and world.market_volume==5 and world.shop_stock.get(shop)=={"grain":2,"cost":2}, "商铺抢占居民口粮或虚增进货")
	_check(families[0]["cash"]==45 and families[1]["cash"]==37 and families[2]["cash"]==38, "进货金币账未守恒")
	var snapshot: Dictionary = world.snapshot()
	var replay: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(snapshot)))
	_check(replay!=null and replay.shop_stock==world.shop_stock, "商铺原料或成本未从存档恢复")
	snapshot["version"] = 39
	snapshot.erase("shop_stock")
	var legacy: RefCounted = State.from_snapshot(snapshot)
	_check(legacy!=null and legacy.shop_stock.is_empty(), "旧档不能从空库存开始进货")
	_check(Economy._consume_shop_stock(world,shop,1)==1 and world.shop_stock.get(shop)=={"grain":1,"cost":1}, "营业未按库存扣除原料和成本")
	_check(Economy._consume_shop_stock(world,shop,1)==1 and world.shop_stock.is_empty(), "耗尽库存未结清进货成本")


# 正常界面验收：没有旧测试开关，默认启用户籍并显示新建造分类。
func _check_player_view() -> void:
	var main: Control = load("res://scenes/world_prototype.tscn").instantiate()
	main.store_path_override = ProjectSettings.globalize_path("res://local_data/tests/household_%d.db" % Time.get_ticks_usec())
	root.add_child(main)
	_check(main.household_list.item_count == 12 and main.household_list.get_item_text(0).contains("亩") and main.household_detail.text.contains("文才"), "默认界面未打开新版户籍")
	_check(main.build_toolbar.get_child(1).get_popup().item_count == 1 and main.build_toolbar.get_child(3).get_popup().item_count == 4, "新版仍展示官营农渔或缺少市政建造")
	_check(not main.build_palette.visible and not main.management_drawer.visible and not main.resource_summary.visible and main.map_tools.visible,"地图式主界面默认展开了多余面板")
	main._open_exams()
	_check(main.exam_window.visible and main.exam_window.subject.item_count==6 and main.exam_window.report.text.contains("暂无考期"),"科举政务窗口无法打开")
	main.exam_window.hide()
	main.build_entry.pressed.emit()
	var education_menu: PopupMenu = main.build_toolbar.get_child(4).get_popup()
	_check(education_menu.item_count==6 and education_menu.get_item_text(0).contains("学堂") and education_menu.get_item_text(3).contains("武堂"),"教育菜单缺少学堂或武堂")
	_check(main.build_palette.visible,"建造入口无法展开分类")
	main.region_toggle.pressed.emit()
	_check(main.region_overview.visible and not main.build_palette.visible and not main.map_tools.visible,"进区域图未收起地图工具")
	main.region_toggle.pressed.emit()
	_check(main.town_view.visible and main.map_tools.visible,"返回城镇未恢复地图工具")
	main.world.paused = false
	main.clock.advance(State.DAY_TICKS)
	main.world.paused = true
	main._refresh()
	var claim: Dictionary = {"owner":0,"day":1,"crop":0,"acres":4}
	main.world.household_economy["families"][0]["cash"] = 99
	main.world.building_permits.clear()
	main.world.chancery["claims"] = [claim, {"owner":1,"day":1,"crop":0,"acres":4}]
	main.world.household_economy["families"][1]["cash"] = 0
	main._open_memorial_window()
	main._review_memorial_batch()
	_check(main.memorial_batch.visible and main.world.chancery["claims"].has(claim), "批复未要求确认或提前消耗申请")
	main.memorial_batch.hide()
	main.memorial_batch.confirmed.emit()
	_check(not main.world.chancery["claims"].has(claim) and main.world.chancery["claims"].size()==1 and main.memorial_detail.text.contains("已批准 1 项，1 项仍待处理"), "已确认的批复没有处理垦荒申请")
	main._save()
	_check(main.store.load_world() != null, "正常界面的新版存档无法重读")
	var path: String = main.store_path_override
	main.free()
	DirAccess.remove_absolute(path)


# 皇家工程验收：发标、预算、材料、民居、自有店铺分红和自动读档共用现有世界。
func _check_royal_works() -> void:
	var works = State.Works
	var world: RefCounted = State.new()
	Economy.activate(world,71342)
	world.capital_layout = true
	var family: Dictionary = world.household_economy["families"][2]
	family["cash"] = 500
	var inn: String = Market.found(world,Vector2i(16,12),Catalog.INN)
	world.household_economy["property"][inn] = 2
	var initial: Dictionary = works.quote(world,inn)
	_check(initial["days"]==0 and works.distribute(world,inn,34)==0,"没有持股时也应记录净利")
	var offer: Dictionary = works.quote(world,inn)
	var balance: int = world.resources["gold"]
	var due: int = works.share_price(offer["value"],0,13)
	_check(offer["value"]>initial["value"] and not works.invest(world,inn,13,initial),"营业利润未影响估值或过时报价被接受")
	_check(works.invest(world,inn,13,offer) and world.resources["gold"]==balance-due and family["cash"]==500+due,"认购未按实际股比收费")
	_check(works.distribute(world,inn,34)==4 and world.royal_works["dividends"]==4,"分红未按净利和比例计算")
	var partial: Dictionary = works.quote(world,inn)
	_check(not works.invest(world,inn,87,partial),"资金不足仍可收购")
	world.resources["gold"] = 2000
	_check(works.invest(world,inn,87,partial) and works.quote(world,inn)["share"]==100,"收购未取得全部股份")
	_check(works.distribute(world,inn,34)==34 and works.distribute(world,inn,-8)==0,"全资分红或亏损记录错误")
	var road := Vector2i(13,12)
	_check(works.publish(world,road)["ok"] and not works.publish(world,road)["ok"],"重复投标覆盖地块")
	_check(State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot()))) != null,"待投标订单无法读档")
	world.paused = false
	Clock.new(world).advance(State.DAY_TICKS)
	var orders: Array = world.royal_works["roads"]
	_check(not orders.is_empty() and orders[0]["owner"]>=0 and orders[0]["bid"]>=30 and orders[0]["stock"],"报价、中标或备料未执行")
	var awarded: Array = world.royal_works["tenders"]
	_check(awarded.size()==1 and awarded[0]["owner"]==orders[0]["owner"] and awarded[0]["finished"]==0,"承建户档案缺少中标记录")
	Clock.new(world).advance(25)
	var roadwork: Dictionary = works.road_site(world,[road.x,road.y])
	_check(not roadwork.is_empty() and roadwork["work_done"]>=25 and world.royal_works["paid"]==0,"未按施工进度修路或提前支付工程款")
	_check(State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot())))!=null,"道路承包工地和占位不能同时读档")
	var reserved_wood: int = world.resources["wood"]
	var reserved_stone: int = world.resources["stone"]
	world.resources["wood"]=0
	world.resources["stone"]=0
	Clock.new(world).advance(State.DAY_TICKS-25)
	_check(awarded[0]["finished"]>0,"验收没有更新承建户档案")
	world.resources["wood"]=reserved_wood
	world.resources["stone"]=reserved_stone
	_check(world.royal_works["roads"].is_empty() and world.royal_works["paid"]>=30,"发包工程未交工付款")
	_check(world.royal_works["wood"]>=3 and world.royal_works["stone"]>=6 and world.royal_works["sales"]>0,"没有向皇家收取材料费")
	var housing: Array = world.building_permits.filter(func(item:Dictionary)->bool: return item["kind"]=="b_house")
	_check(not housing.is_empty() and world.royal_works["homes"].is_empty(),"住房压力未呈报住宅或跳过审批")
	if not housing.is_empty():
		_check(State.Permits.rule(world,housing[0],true)["reason"]=="" and not world.royal_works["homes"].is_empty(),"批准后未创建设有产权的自建房工地")
	var reports: Array = world.chancery["items"]
	_check(reports.any(func(row:Dictionary)->bool: return row["title"]=="道路工程中标") and reports.any(func(row:Dictionary)->bool: return row["title"]=="道路完工验收"),"工程中标或验收未归档")
	_check(State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot()))) != null,"施工、住宅产权或股权未恢复")

	var scene: PackedScene = load("res://scenes/world_prototype.tscn")
	var path: String = ProjectSettings.globalize_path("res://local_data/tests/exit_auto_%d.db" % Time.get_ticks_usec())
	var first: Control = scene.instantiate()
	first.store_path_override = path
	first.auto_lifecycle_for_test = true
	root.add_child(first)
	first.world = world
	_check(first._save_on_exit(),"退出自动保存写入失败")
	first.free()
	var second: Control = scene.instantiate()
	second.store_path_override = path
	second.auto_lifecycle_for_test = true
	root.add_child(second)
	_check(second.world.tick == world.tick and second.world.royal_works == world.royal_works,"进入游戏未自动读取最近存档")
	second.free()
	auto_accept_quit = true
	DirAccess.remove_absolute(path)


# 户籍验收：成年保留姓名，实征有据，住所和搜索可从读档恢复。
func _check_register() -> void:
	var world: RefCounted = State.new()
	Economy.activate(world,71342)
	world.capital_layout=true
	world.resources["food"]=500
	var entry: Dictionary = world.snapshot()["resident_register"][0]
	var child: Dictionary = entry["people"].back()
	var date: int = child["majority"]
	world.paused=false
	Clock.new(world).advance(State.DAY_TICKS*(date-1))
	world.paused=true
	var ready: Dictionary = world.resident_register[0]["people"][2]
	_check(ready["name"]==child["name"] and State.Register.age(ready,date)==18,"成年使登记姓名变化")
	var state: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot())))
	_check(state!=null and state.resident_register==world.resident_register,"住址、成员及实征记录未成功恢复")
	_check(world.resident_register[0]["address"]!="","人口基础地址未分配")

# 郊地验收：旧档整块迁出并保留资产ID、人员、收据和户口，迁后可再次读档。
func _check_rural_migration() -> void:
	var world: RefCounted = State.new()
	Economy.activate(world,71342)
	world.capital_layout = true
	var farm: String = Market.found(world,Vector2i(29,14),Catalog.FARM)
	var ranch: String = Market.found(world,Vector2i(39,14),Catalog.for_construction("b_ranch",true))
	world.household_economy["property"][farm]=1
	var barracks: String = Market.found(world,Vector2i(63,14),Catalog.for_construction("b_barracks",true))
	var before: Dictionary = world.snapshot()
	before["version"]=31
	before["royal_works"].erase("profits")
	before["royal_works"].erase("tenders")
	_check(State.from_snapshot(world.snapshot())==null,"新档允许农牧地与城市边界相交")
	var migrated: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(before)))
	_check(migrated!=null,"旧档城市农牧地无法迁移")
	if migrated==null:
		return
	var ranch_present: bool = false
	for record: Dictionary in migrated.buildings:
		if record["def_id"] in State.Rural.FARM_KINDS:
			var at := Vector2i(record["cell"][0],record["cell"][1])
			_check(not State.Capital.OUTER.intersects(Rect2i(at,Catalog.footprint(record))),"农牧地未完全迁出城")
			ranch_present=ranch_present or record["id"]==ranch
	var camps: Array = migrated.buildings.filter(func(record:Dictionary)->bool: return record["id"]==barracks)
	_check(ranch_present and migrated.household_economy["property"][farm]==1 and not camps.is_empty(),"迁址丢失牧场、军营或农田地契")
	_check(not State.Rural.Place.check_building(Vector2i(63,14),Catalog.BARRACKS,{},true)["ok"],"城内仍可新增军营")
	_check(migrated.resources==world.resources and State.from_snapshot(JSON.parse_string(JSON.stringify(migrated.snapshot())))!=null,"迁址扣费或新档无法读取")
	_check(not State.Rural.Place.check_building(Vector2i(39,14),Catalog.RANCH,{},true)["ok"],"城内仍可新增牧场")
	var lots: Array[Dictionary] = State.Rural.lots(migrated)
	var routes: Dictionary = State.Rural.routes(migrated,lots)
	_check(not routes.is_empty() and routes.size()==lots.size(),"迁后农户没有通勤路线")

# 审批验收：田权在批准前不入账，重复审批和驳回不扣款，结算与奏章跨存档可复核。
func _check_reclamation() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	Economy.activate(world,71342)
	world.assign_builders(0)
	var owner: int = 1
	var family: Dictionary = world.household_economy["families"][owner]
	family["cash"]=140
	var request: Dictionary = {"owner":owner,"day":1,"crop":1,"acres":4}
	var rejected: Dictionary = {"owner":2,"day":1,"crop":0,"acres":3}
	world.chancery["claims"].append_array([request,rejected])
	var old_wood: int = world.resources["wood"]
	_check(family["land"]==0 and world.chancery["fields"].is_empty(),"未审批就出现农田或地权")
	_check(State.Rural.rule(world,rejected,false)=="" and world.chancery["fields"].is_empty(),"驳回误发地权")
	_check(State.Rural.rule(world,request,true)=="" and family["land"]==4 and family["cash"]==100 and world.resources["wood"]==old_wood-4,"批准账目不一致")
	_check(State.Rural.rule(world,request,true)!="" and world.chancery["fields"].size()==1,"重复审批产生新田")
	var field: Dictionary = world.chancery["fields"].values()[0]
	var record: Dictionary = world.buildings.back()
	_check(record["state"]=="constructing" and record["work_done"]==0 and State.Rural.harvest(world,owner,4,100)==0 and field["yield"]==-1,"批准后的田块越过垦田过程或提前产粮")
	world.paused=false
	Clock.new(world).advance(7)
	_check(record["state"]=="constructing" and record["work_done"]==7,"垦田没有逐步推进")
	var mid: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot())))
	_check(mid!=null and mid.buildings.back()["work_done"]==7 and mid.buildings.back()["state"]=="constructing","施工中存档丢失工序")
	Clock.new(world).advance(9)
	_check(record["state"]=="ready","完成整地播种后没有转为可用田块")
	var result: int = State.Rural.harvest(world,owner,4,100)
	_check(field["crop"]==1 and field["yield"]==result and result==6,"单田作物或收成公式不正确")
	var restored: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot())))
	_check(restored!=null and restored.chancery==world.chancery,"奏章、拒绝历史或产量未跨存档保持")

# 旧路恢复：复现已满铺设但错过日结的进度，并检查缺料状态与补料后的即时验收。
func _check_legacy_road_acceptance() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	Economy.activate(world,71342)
	for family: Dictionary in world.household_economy["families"]:
		family["cash"]=500
	var coordinate := Vector2i(20,14)
	var service = State.Works
	_check(service.publish(world,coordinate)["ok"],"测试街道发标失败")
	world.paused=false
	Clock.new(world).advance(State.DAY_TICKS)
	Clock.new(world).advance(1)
	var raw: Dictionary = world.snapshot()
	raw["version"]=34
	raw["population_report"].erase("exits")
	raw["royal_works"].erase("tenders")
	var order: Dictionary = raw["royal_works"]["roads"][0]
	order.erase("stock")
	order.erase("hire")
	raw["chancery"]["items"]=[]
	for record: Dictionary in raw["buildings"]:
		if record["def_id"]=="b_road":
			record["work_done"]=State.DAY_TICKS-1
	raw["tick"]+=17
	var legacy: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(raw)))
	_check(legacy!=null,"旧版99%工地无法读档")
	if legacy==null:
		return
	var archive: Array = legacy.royal_works["tenders"]
	_check(archive.size()==1 and archive[0]["owner"]==order["owner"],"旧工地的中标户未迁移")
	legacy.resources["stone"]=0
	var contract: Dictionary = legacy.royal_works["roads"][0]
	Clock.new(legacy).advance(1)
	_check(service.road_status(legacy,contract).contains("木材或石材"),"工程卡点未给出缺料说明")
	legacy.resources["stone"]=6
	var paid: int = legacy.royal_works["paid"]
	Clock.new(legacy).advance(1)
	_check(legacy.royal_works["roads"].is_empty() and legacy.royal_works["paid"]==paid+contract["bid"] and archive[0]["finished"]==legacy.current_day(),"补料后未在同日验收")
	Clock.new(legacy).advance(1)
	_check(legacy.royal_works["paid"]==paid+contract["bid"],"验收后重复结款")

# 营造审批：验证分级、未批不支出、驳回释放位置及批准后保留等级。
func _check_manor_permits() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	Economy.activate(world,71342)
	var family: Dictionary = world.household_economy["families"][0]
	family["land"]=0
	for sample: Vector2i in [Vector2i(450,1),Vector2i(850,2),Vector2i(1750,3)]:
		family["cash"]=sample.x
		_check(State.Permits.manor_level(world,0)==sample.y,"宅院资产等级错误")
	world.household_economy["civil"]=0
	family["cash"]=625
	_check(State.Permits.manor_level(world,0)==2,"文职未影响准入等级")
	world.household_economy["civil"]=-1
	family["cash"]=1750
	world.resources["stone"]=150
	var ways: Dictionary = State.DistrictMarket.Streets.network(world.buildings,true)
	var definition: Resource = Catalog.for_construction("b_manor",true)
	var paths: Array[Vector2i] = []
	paths.assign(ways.keys())
	var at: Vector2i = Economy._shop_site(paths,[],definition,world.occupied_cells(),true)
	var before: Dictionary = world.resources.duplicate()
	_check(State.Permits.submit(world,"b_manor",at,true,0,3),"宅院申请未提交")
	if world.building_permits.is_empty():
		return
	var item: Dictionary = world.building_permits[0]
	_check(world.buildings.size()==1 and world.resources==before and family["cash"]==1750,"待批申请发生开工或扣费")
	var copied: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot())))
	_check(copied!=null and copied.building_permits==world.building_permits,"申请未持久化")
	_check(State.Permits.rule(world,item,false)["reason"]=="" and not world.occupied_cells().has(at),"驳回后地块仍被占用")
	_check(State.Permits.submit(world,"b_manor",at,true,0,3),"释放地块后不能重新申请")
	_check(State.Permits.rule(world,world.building_permits[0],true)["reason"]=="","准予建造后没有开工")
	_check(world.buildings.back()["level"]==3 and world.buildings.back()["state"]=="constructing","开工丢失宅院等级")

# 招工竞争：两条路竞争两名居民，下一次换班仍未招齐就由玩家决定是否重发。
func _check_road_hiring() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	Economy.activate(world,71342)
	for family: Dictionary in world.household_economy["families"]:
		family["cash"]=500
	var works = State.Works
	var first:=Vector2i(20,14)
	var second:=Vector2i(24,14)
	_check(works.publish(world,first)["ok"] and works.publish(world,second)["ok"],"双工程样本无法发标")
	world.last_settled_day=1
	world.tick=State.DAY_TICKS
	# 以原有人口模拟官府和其他生产已占用余下岗位。
	world.builders=world.workforce_capacity()-2
	works.settle(world)
	var orders: Array = world.royal_works["roads"]
	if orders.size()!=2:
		_check(false,"第二条工程未保留")
		return
	works.advance_contracts(world)
	var active: int = 0
	var waiting: Dictionary = {}
	for order: Dictionary in orders:
		if works.Labor.working(world,order):
			active+=1
		else:
			waiting=order
	_check(active==1 and world.idle_workers()==0 and not waiting.is_empty(),"两条工程重复占用同一批工人")
	if waiting.is_empty():
		return
	_check(works.road_site(world,waiting["cell"]).is_empty() and works.road_status(world,waiting).begins_with("待招工"),"缺人仍然开工")
	world.builders=world.workforce_capacity()
	world.tick+=State.DAY_TICKS*3
	works.Labor.hire(world)
	_check(waiting["hire"]["alerted"] and works.resolve_shortage(world,waiting,false).is_empty(),"逾期不能延期")
	world.tick+=State.DAY_TICKS*3
	works.Labor.hire(world)
	_check(works.resolve_shortage(world,waiting,true).is_empty() and waiting["owner"]==-1,"重发工程没有归还工班或退出旧中标状态")

# 边界验收：同时覆盖低价街道、抢工后的民建停工、农渔雇工和奏章到期。
func _check_civic_repairs() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	Economy.activate(world,71342)
	world.tick=State.DAY_TICKS
	world.assign_builders(0)
	var order: Dictionary={"cell":[20,14],"owner":1,"bid":30,"due":1,"stock":true,"hire":State.Works.Labor.blank()}
	order["hire"]["deadline"]=4
	world.royal_works["roads"].append(order)
	State.Works.Labor.hire(world)
	_check(order["hire"]["wage"]==3 and State.Works.Labor.count(order)==2,"低价工程再度只够一个人的工资")
	order["hire"]["crew"]={"0":world.households[0]["adults"]}
	order["hire"]["paid_day"]=0
	var id: String = Market.found(world,Vector2i(30,10),Catalog.for_construction("b_manor",true),20)
	world.household_economy["property"][id]=0
	world.advance_construction()
	_check(world.buildings.back()["work_done"]==0 and world.construction_crews()[id]==0,"已被道路聘用的住户仍能自建")
	var jobs: Array[Dictionary] = [{"id":0,"land":5,"fish":0,"farm":0,"workers":1},{"id":1,"land":0,"fish":0,"farm":0,"workers":1}]
	var family: Array = [{"cash":50,"boats":0,"income":0,"hired":0},{"cash":50,"boats":0,"income":0,"hired":0}]
	Economy._hire(family,jobs,jobs.duplicate())
	_check(family[0]["hired"]==1 and jobs[1]["workers"]==0,"农户没能跳过本户雇到下一户")
	var cell:=Vector2i(50,14)
	_check(State.Permits.submit(world,"b_road",cell,true),"到期测试无法创建奏章")
	world.tick+=State.DAY_TICKS*State.Permits.MAX_PENDING_DAYS
	State.Permits.expire(world)
	_check(world.building_permits.is_empty() and not world.occupied_cells().has(cell),"建造申请到期后没有释放地块")
