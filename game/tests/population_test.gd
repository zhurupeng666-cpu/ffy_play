## 文件用途：验证迁入、出生、儿童成年和领主劳役的分账与存档。
extends SceneTree

const State = preload("res://scripts/world_state.gd")
const Clock = preload("res://scripts/strategic_clock.gd")
const Build = preload("res://scripts/construction_service.gd")
const Removal = preload("res://scripts/removal_service.gd")
const Population = preload("res://scripts/population_service.gd")
const Estate = preload("res://scripts/estate_labor.gd")
const Store = preload("res://scripts/world_save_repository.gd")
var failed: bool = false


# 启动验收：覆盖真实日结和隔离的SQLite读写。
func _initialize() -> void:
	call_deferred("_run")


# 断言收集：失败时汇报并给构建返回非零结果。
func _check(condition: bool, message: String) -> void:
	if not condition:
		failed = true
		push_error(message)


# 人口验收：先迁入再结算新增人口口粮，儿童到期才增加劳动力。
func _check_families(store: RefCounted) -> void:
	var world: RefCounted = State.new()
	_check(not Population.growth_block(world, 3).is_empty(), "住房满仍具备迁入资格")
	world.resources["food"] = 1000
	var house: Dictionary = Build.execute(world, "b_house", Vector2i(2, 2), "family-house")
	_check(house["ok"], "人口测试住宅建造失败")
	world.paused = false
	Clock.new(world).advance(2 * State.DAY_TICKS)
	_check(world.housing_capacity() == 40 and world.population == 30, "人口在检查日前增长")
	_check(Population.growth_block(world, 3).contains("满意度"), "满意度不足未拦截移民")
	world.satisfaction = 60
	var saved_food: int = world.resources["food"]
	world.resources["food"] = 48
	_check(Population.growth_block(world, 3).contains("51"), "居民增员未按入住后计算口粮储备")
	world.resources["food"] = saved_food
	Clock.new(world).advance(State.DAY_TICKS)
	_check(world.current_day() == 4 and world.population == 33 and world.dependents == 7 and world.workforce_capacity() == 26, "移民家庭增量错误")
	_check(world.last_food_ledger["needed"] == 15 and world.households[-1]["children"] == [16], "迁入档日结归属或移民儿童成年日有误")
	Clock.new(world).advance(3 * State.DAY_TICKS)
	_check(world.current_day() == 7 and world.population == 37 and world.dependents == 9 and world.last_food_ledger["needed"] == 17, "出生或第二户移民未正确计数")
	var has_birth: bool = false
	for family: Dictionary in world.households:
		has_birth = has_birth or family["children"].has(25)
	_check(has_birth and world.population_report["born"] == 1, "新生儿童成年计划丢失")
	_check(store.save_world(world), "增长当日无法保存")
	var loaded: RefCounted = store.load_world()
	_check(loaded != null and loaded.snapshot() == world.snapshot(), "增长当天历史粮食、税收或家庭无法恢复")
	if loaded == null:
		return
	var bad: Dictionary = loaded.snapshot()
	bad["households"][0]["children"] = [loaded.current_day()]
	_check(State.from_snapshot(bad) == null, "接受已到期仍标为儿童的坏档")
	var before: Dictionary = loaded.snapshot()
	loaded.settle_days()
	_check(loaded.snapshot() == before, "读档重复出生或迁入")
	Clock.new(loaded).advance(8 * State.DAY_TICKS)
	var before_adult: int = loaded.workforce_capacity()
	var old_pop: int = loaded.population
	Clock.new(loaded).advance(State.DAY_TICKS)
	_check(loaded.current_day() == 16 and loaded.population == old_pop and loaded.workforce_capacity() == before_adult + 1 and loaded.population_report["matured"] == 1, "移民儿童未按期成年或成年时重复增加人口")
	Clock.new(loaded).advance(8 * State.DAY_TICKS)
	before_adult = loaded.workforce_capacity()
	Clock.new(loaded).advance(State.DAY_TICKS)
	_check(loaded.current_day() == 25 and loaded.workforce_capacity() == before_adult + 1, "出生儿童没有转为劳动力")


# 退休验收：跨过生日的那次日结保留居民与口粮，只减少次日可用劳力。
func _check_retirement() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	State.HouseEconomy.activate(world,12345)
	State.Register.sync_people(world)
	var person: Dictionary = world.resident_register[0]["people"][0]
	person["majority"]=2-(65-18)*120
	var name: String = person["name"]
	var capacity: int = world.workforce_capacity()
	world.paused=false
	Clock.new(world).advance(State.DAY_TICKS)
	_check(world.population==30 and world.workforce_capacity()==capacity-1 and world.household_workers(0)==1,"退休未正确扣除劳力")
	_check(world.resident_register[0]["people"][0]["name"]==name and State.Register.identity(world,0,0).contains("退休"),"退休后在籍身份未保留")
	var saved: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot())))
	_check(saved!=null and saved.workforce_capacity()==capacity-1,"退休档未恢复劳力")


# 继承验收：户主离世不抹掉房号和历史，最后一位成员离世则挂起产权。
func _check_succession() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	State.HouseEconomy.activate(world,43134)
	State.Register.sync_people(world)
	var former: Dictionary = world.resident_register[0]["people"][0]
	var heir: Dictionary = world.resident_register[0]["people"][1]
	var heir_name: String = heir["name"]
	former["majority"]=2-(92-18)*120
	var shop: String = State.DistrictMarket.found(world,Vector2i(16,12),State.Catalog.INN)
	var families: Array = world.household_economy["families"]
	world.household_economy["property"][shop]=0
	world.royal_works["shares"][shop]=35
	world.royal_works["profits"][shop]=[24]
	world.shop_stock[shop]={"grain":2,"cost":2}
	world.paused=false
	Clock.new(world).advance(State.DAY_TICKS)
	_check(world.population==29 and world.household_name(0)==heir_name+"家" and world.household_economy["property"][shop]==0,"户主离世后户号、继承人或产业未保留")
	_check(world.population_report["exits"]==1 and State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot())))!=null,"人口减少后当日账无法恢复")
	# 在隔离样本中确认迁出意向；维持无工作且现金不足直到复核。
	var day: int = world.current_day()
	world.resident_exits["0"]["streak"]=6
	world.resident_exits["0"]["notice"]=day
	world.resident_register[0]["address"]=""
	families[0]["cash"]=0
	for elapsed: int in range(3):
		world.tick+=State.DAY_TICKS
		world.last_settled_day+=1
		world.resident_activity[0]={"working":false,"unmet":0}
		State.Lifecycle.advance_exits(world)
	_check(world.resident_exits["0"]["closed"]=="迁出" and world.households[0]["children"].is_empty() and world.resident_register[0]["people"].is_empty(),"整户迁出未封存原户资料")
	world.royal_works["profits"][shop]=[24]
	world.shop_stock[shop]={"grain":2,"cost":2}
	var queue: Array[Dictionary] = State.Succession.pending(world)
	_check(queue.size()==1 and queue[0]["stake"]==65,"产权清单未按原户民间股份列示")
	if queue.is_empty():
		return
	var transfer: Dictionary = queue[0]
	var fee: int = transfer["value"]
	_check(not State.Succession.approve(world,transfer,1).is_empty(),"资金不足仍获准产权交接")
	var before: int = families[0]["cash"]
	families[1]["cash"]=fee+7
	var main: Control = load("res://scenes/world_prototype.tscn").instantiate()
	main.store_path_override=ProjectSettings.globalize_path("res://local_data/tests/succession_%d.db" % Time.get_ticks_usec())
	root.add_child(main)
	main.world=world
	main._refresh()
	main._open_memorial_window()
	main.memorial_filter.select(main.memorial_filter.item_count-1)
	main._populate_memorial()
	_check(main.transfer_actions.visible and main.memorial_detail.text.contains("65%"),"产权交接未接入奏章")
	for option: int in range(main.transfer_receiver.item_count):
		if main.transfer_receiver.get_item_id(option)==1:
			main.transfer_receiver.select(option)
			main._approve_succession()
			break
	var path: String = main.store_path_override
	main.free()
	DirAccess.remove_absolute(path)
	_check(families[0]["cash"]==before+fee and families[1]["cash"]==7 and world.household_economy["property"][shop]==1,"成交价未从买家转入原户清算账")
	_check(world.royal_works["shares"][shop]==35 and world.royal_works["profits"][shop]==[24] and world.shop_stock[shop]=={"grain":2,"cost":2},"商铺交接丢失股份、利润或存料")
	_check(not State.Succession.approve(world,transfer,1).is_empty() and State.Succession.pending(world).is_empty(),"重复审批仍能成交")


# 托管验收：幼年继承人保留在籍房号，成年时接任并恢复劳力。
func _check_child_heir() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	State.HouseEconomy.activate(world,32115)
	State.Register.sync_people(world)
	var people: Array = world.resident_register[0]["people"]
	for index: int in range(2):
		people[index]["majority"]=2-(92-18)*120
	var child: Dictionary = people[2]
	var date: int = child["majority"]
	var name: String = child["name"]
	world.paused=false
	Clock.new(world).advance(State.DAY_TICKS)
	_check(world.households[0]["adults"]==0 and world.household_name(0)==name+"家" and world.resident_register[0]["address"]!="","未成年继承人丢失户籍或住所")
	_check(State.Succession.pending(world).is_empty() and world.chancery["items"].any(func(row:Dictionary)->bool: return row["title"]=="未成年户产托管"),"未成年户产进入转卖队列")
	Clock.new(world).advance((date-world.current_day())*State.DAY_TICKS)
	_check(world.household_workers(0)==1 and world.household_name(0)==name+"家" and world.chancery["items"].any(func(row:Dictionary)->bool: return row["title"]=="继承人成年"),"未成年继承人成年后没有接任")


# 工程交接验收：即使工地临近完工，空户不可结款；承建人变更不改进度和备料。
func _check_contract_transfer() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	State.HouseEconomy.activate(world,71342)
	var families: Array = world.household_economy["families"]
	for family: Dictionary in families:
		family["cash"]=420
	_check(State.Works.publish(world,Vector2i(13,12))["ok"],"道路交接测试未能发包")
	world.paused=false
	Clock.new(world).advance(State.DAY_TICKS+25)
	var order: Dictionary = world.royal_works["roads"][0]
	var work: Dictionary = State.Works.road_site(world,order["cell"])
	var owner: int = order["owner"]
	var buyer: int = (owner+1)%families.size()
	var progress: int = work["work_done"]
	var stock: bool = order["stock"]
	world.resident_exits[str(owner)]={"closed":"迁出","day":world.current_day()}
	world.households[owner]["adults"]=0
	var found: Array[Dictionary] = State.Succession.pending(world).filter(func(row:Dictionary)->bool: return row["kind"]=="contract")
	_check(found.size()==1 and State.Works.road_status(world,order)=="待承建人交接","原承建人离开后未冻结工程")
	if found.is_empty():
		return
	_check(State.Succession.approve(world,found[0],buyer).is_empty() and order["owner"]==buyer,"承建合同交接失败")
	_check(work["work_done"]==progress and order["stock"]==stock and order["hire"]["crew"].is_empty(),"道路交接损失工程进度、材料或误沿用原工班")
	var history: Array = world.royal_works["tenders"]
	_check(history[-2]["finished"]==-1 and history[-1]["owner"]==buyer and history[-1]["finished"]==0,"工程清算未保留各户中标历史")


# 迁出日验收：从奏报前到迁出后实际日结，验证档案和上日账跨过低于30人的边界。
func _check_migration_exit() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	State.HouseEconomy.activate(world,55513)
	State.Register.sync_people(world)
	world.resources["food"]=0
	var population: int = world.population
	world.paused=false
	Clock.new(world).advance(6*State.DAY_TICKS)
	_check(world.resident_exits.values().any(func(entry:Dictionary)->bool: return entry["notice"]>0),"连续缺粮没有发出迁出意向")
	var replay: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot())))
	_check(replay!=null,"迁出意向存档无法恢复")
	if replay==null:
		return
	var saved_food: RefCounted = State.from_snapshot(world.snapshot())
	saved_food.resources["food"]=500
	for family: Dictionary in saved_food.household_economy["families"]:
		family["cash"]=100
	Clock.new(saved_food).advance(State.DAY_TICKS)
	_check(saved_food.resident_exits.values().all(func(entry:Dictionary)->bool: return entry["notice"]==0),"口粮和生计改善后未撤回迁出")
	Clock.new(world).advance(3*State.DAY_TICKS)
	Clock.new(replay).advance(3*State.DAY_TICKS)
	_check(world.population<population and world.population_report["exits"]>0,"迁出复核未办理")
	_check(world.snapshot()==replay.snapshot() and State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot())))!=null,"迁出日重放或低于30人存档失败")


# 成长验收：独立潜力、有限培养账、真实岗位及读档重放共同核对。
func _check_personal_growth() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	State.HouseEconomy.activate(world,52273)
	State.Register.sync_people(world)
	var people: Array = world.resident_register[0]["people"]
	_check(people[0]["profile"]["id"]!=people[1]["profile"]["id"] and people[0]["profile"]["potential"]!=people[1]["profile"]["potential"],"同户成员共用潜力")
	var legacy: Dictionary = world.snapshot()
	legacy["version"]=42
	legacy.erase("next_resident_id")
	var migrated: RefCounted = State.from_snapshot(legacy)
	_check(migrated!=null and migrated.resident_register==world.resident_register,"旧档补个人编号不稳定")
	var families: Array = world.household_economy["families"]
	var child: Dictionary = people[2]["profile"]
	child["potential"][1]=100
	var day: int = world.current_day()
	var job: Dictionary = {"id":0,"due":0,"land":0,"teams":{}}
	var jobs: Array[Dictionary] = [job]
	families[0]["cash"]=42
	State.Growth.develop(world,jobs,day)
	_check(child["training"]==0 and families[0]["cash"]==42,"资金不足的家庭仍然扣学费")
	families[0]["cash"]=130
	State.Growth.develop(world,jobs,day+1)
	_check(child["training"]==1 and child["skills"][1]>0 and families[0]["cash"]==128,"家庭资源未转为真实培养或重复扣款")
	var low: Dictionary = child.duplicate(true)
	low["potential"][1]=20
	_check(State.Growth.opportunity_score(child,1,50,10)>State.Growth.opportunity_score(low,1,50,10),"同家境下潜力未影响机会竞争")
	world.paused=false
	Clock.new(world).advance(3*State.DAY_TICKS)
	var grown: Dictionary = world.resident_register[0]["people"][0]["profile"]
	_check(grown["days"]==3 and grown["work_day"]==3,"岗位成长未按人且每天只记一次")
	var saved: Dictionary = world.snapshot()
	var loaded: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(saved)))
	_check(loaded!=null and loaded.snapshot()==saved,"居民潜力与履历存档不一致")
	if loaded!=null:
		Clock.new(world).advance(2*State.DAY_TICKS)
		Clock.new(loaded).advance(2*State.DAY_TICKS)
		_check(world.snapshot()==loaded.snapshot(),"读档后工作和成长没有重现")
	var invalid: Dictionary = saved.duplicate(true)
	invalid["resident_register"][0]["people"][1]["profile"]["id"]=invalid["resident_register"][0]["people"][0]["profile"]["id"]
	_check(State.from_snapshot(invalid)==null,"存档接受重复个人编号")


# 教育验收：施工需审批，文武独立招生，助学、结业和存档均能核对。
func _check_education() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	State.HouseEconomy.activate(world,52273)
	State.Register.sync_people(world)
	world.resources={"gold":2200,"wood":800,"stone":800,"food":500}
	_authorize_school_fixture(world)
	var schools: Array[String] = []
	for kind: String in ["b_academy","b_martial_school"]:
		for x: int in range(14,65,6):
			if State.Permits.submit(world,kind,Vector2i(x,12),false,0):
				var permit: Dictionary = world.building_permits.back()
				var approval: Dictionary = State.Permits.rule(world,permit,true)
				if approval["reason"].is_empty():
					schools.append(approval["id"])
					break
	_check(schools.size()==2 and State.Education.schools(world).is_empty(),"学堂武堂无法施工，或未完工已招生")
	if schools.size()!=2:
		return
	for record: Dictionary in world.buildings:
		if record["id"] in schools:
			record["state"]="ready"
			record["work_done"]=record["work_required"]
	var families: Array = world.household_economy["families"]
	var profiles: Dictionary = {}
	for owner: int in range(world.resident_register.size()):
		families[owner]["cash"]=40 if owner<4 else 190
		for person: Dictionary in world.resident_register[owner]["people"]:
			var profile: Dictionary = person["profile"]
			profile["potential"][0]=85
			profile["potential"][1]=85
			profiles[str(profile["id"])]=profile
	world.paused=false
	Clock.new(world).advance(State.DAY_TICKS)
	var academy: Array[Dictionary] = State.Education.roster(world,schools[0])
	var martial: Array[Dictionary] = State.Education.roster(world,schools[1])
	_check(academy.size()==8 and martial.size()==6 and world.education["students"].size()==14,"两校招生容量或个人席位冲突")
	for students: Array in [academy,martial]:
		_check(students.filter(func(row:Dictionary)->bool: return row["aid"]).size()==2,"贫困户助学席被其他席位占用")
	_check(not Removal.quote(world,schools[0])["ok"],"允许拆除仍在授课的学堂")
	_check(State.Education.set_intake(world,schools[0],false),"无法暂停招生")
	var raw: Dictionary = world.snapshot()
	var replay: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(raw)))
	_check(replay!=null and replay.education==world.education,"在读学校或助学档案读档丢失")
	if replay==null:
		return
	Clock.new(world).advance(6*State.DAY_TICKS)
	Clock.new(replay).advance(6*State.DAY_TICKS)
	_check(world.education["graduates"].size()==14 and world.education["students"].is_empty(),"修满七个上课日未结业")
	for key: String in world.education["graduates"]:
		var profile: Dictionary = profiles[key.get_slice(":",0)]
		_check(State.Education.show_person(world,profile).contains("结业"),"结业未写入居民册")
	_check(world.snapshot()==replay.snapshot(),"课程和培训收支未能读档重放")
	var ready: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(world.snapshot())))
	_check(ready!=null and ready.household_economy["property"].get(schools[0],-1)==0 and State.Education.roster(world,schools[0]).is_empty(),"结业后仍占据学校或毕业记录不能读档")


# 学校夹具：两名具备资格的教习来自不同家庭，同一户可用家资出资营建。
func _authorize_school_fixture(world: RefCounted) -> void:
	for family: Dictionary in world.household_economy["families"]:
		family["cash"]=4000
	for owner: int in range(4):
		for person: Dictionary in world.resident_register[owner]["people"]:
			var uid: String = str(person["profile"]["id"])
			world.academy["honors"][uid]={"0":80,"1":80}


# 升学验收：两条路线各自逐级建设和入学，初级凭证不能直接跳到最高级。
func _check_education_tiers() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	State.HouseEconomy.activate(world,52273)
	State.Register.sync_people(world)
	world.resources={"gold":10000,"wood":3000,"stone":3000,"food":900}
	_authorize_school_fixture(world)
	var rules = State.Education
	_check(rules.construction_requirement(world,"b_academy_advanced").contains("学堂") and not State.Permits.submit(world,"b_martial_imperial",Vector2i(20,50),false), "进阶教育跳过建校资格")
	var ids: Dictionary = {}
	for kind: String in rules.MENU:
		for x: int in range(20,125,9):
			if not State.Permits.submit(world,kind,Vector2i(x,33),false,0):
				continue
			var result: Dictionary = State.Permits.rule(world,world.building_permits.back(),true)
			if not result["reason"].is_empty():
				continue
			ids[kind]=result["id"]
			var record: Dictionary = world.buildings.back()
			record["state"]="ready"
			record["work_done"]=record["work_required"]
			break
	_check(ids.size()==6,"未能按顺序建齐六类学校")
	if ids.size()!=6:
		return
	for family: Dictionary in world.household_economy["families"]:
		family["cash"]=500
	for entry: Dictionary in world.resident_register:
		for person: Dictionary in entry["people"]:
			person["profile"]["potential"][0]=95
			person["profile"]["potential"][1]=95
	world.paused=false
	var clock: RefCounted = Clock.new(world)
	clock.advance(State.DAY_TICKS)
	_check(rules.roster(world,ids["b_academy_advanced"]).is_empty() and rules.roster(world,ids["b_martial_advanced"]).is_empty(),"初学者直接进入进阶课程")
	clock.advance(7*State.DAY_TICKS)
	_check(not rules.roster(world,ids["b_academy_advanced"]).is_empty() and not rules.roster(world,ids["b_martial_advanced"]).is_empty(),"完成初级后无法升学")
	var middle: Dictionary = world.snapshot()
	var replay: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(middle)))
	_check(replay!=null,"进阶课程中途存档无效")
	if replay==null:
		return
	clock.advance(23*State.DAY_TICKS)
	Clock.new(replay).advance(23*State.DAY_TICKS)
	for kind: String in ["b_academy_imperial","b_martial_imperial"]:
		_check(world.education["graduates"].keys().any(func(key:String)->bool: return key.ends_with(":"+kind)), "最高级课程未结业 "+kind)
	_check(world.snapshot()==replay.snapshot(),"多级升学读档后不一致")
	var raw: Dictionary = world.snapshot()
	_check(State.from_snapshot(raw)!=null,"最高级结业履历未能恢复")
	for key: String in raw["education"]["graduates"].keys():
		if key.ends_with(":b_academy_imperial"):
			raw["education"]["graduates"].erase(key.get_slice(":",0)+":b_academy_advanced")
			break
	_check(State.from_snapshot(raw)==null,"存档允许跳级结业")


# 国有院校验收：跨户升阶、考试选聘、招标占用共享劳力和完工结款。
func _check_national_academy() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	State.HouseEconomy.activate(world,52273)
	State.Register.sync_people(world)
	world.resources={"gold":10000,"wood":3000,"stone":3000,"food":900}
	_check(not State.Permits.submit(world,"b_academy",Vector2i(24,32),false,0),"普通居民能呈报学校")
	var scholar: Dictionary = world.resident_register[0]["people"][0]["profile"]
	scholar["skills"][1]=900
	State.Academy.examine(world,1)
	_check(State.Academy.sponsors(world,"b_academy").has(0),"科举合格大儒不能呈报")
	_authorize_school_fixture(world)
	for sample: Array in [["b_academy",0],["b_academy_advanced",1],["b_academy_imperial",2]]:
		var kind: String = sample[0]
		var owner: int = sample[1]
		var placed: bool = false
		for x: int in range(20,120,10):
			if not State.Permits.submit(world,kind,Vector2i(x,34),false,owner):
				continue
			var result: Dictionary = State.Permits.rule(world,world.building_permits.back(),true,owner==2)
			if not result["reason"].is_empty():
				continue
			placed=true
			if owner!=2:
				world.buildings.back()["state"]="ready"
				world.buildings.back()["work_done"]=world.buildings.back()["work_required"]
			break
		_check(placed,"由不同户呈报的下级院校未解锁上级")
		if not placed:
			return
	var id: String = world.buildings.back()["id"]
	_check(not world.household_economy["property"].has(id) and world.academy["contracts"].has(id),"国有院校被分给呈报户或未发标")
	world.paused=false
	var clock: RefCounted = Clock.new(world)
	clock.advance(State.DAY_TICKS+5)
	_check(world.academy["contracts"][id]["owner"]>=0 and not world.academy["contracts"][id]["crew"].is_empty(),"招标未中标或未从民间招工")
	var raw: Dictionary = world.snapshot()
	var replay: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(raw)))
	_check(replay!=null and replay.snapshot()==raw,"在建国学院招标档不能恢复")
	clock.advance(3*State.DAY_TICKS)
	_check(not world.academy["contracts"].has(id) and world.academy["teachers"].has(id),"工程完工后未由文科中选者任教")
	var uid: int = world.academy["teachers"].get(id,0)
	_check(uid>0 and State.Academy.score(world,uid,1)>=State.Academy.TEACHER_PASS,"未通过科举的人被聘为教习")


# 考举验收：逐级资格只在公榜后生效，财务可改期续办，历史可重放。
func _check_exams() -> void:
	var world: RefCounted = State.new()
	world.capital_layout=true
	State.HouseEconomy.activate(world,52273)
	State.Register.sync_people(world)
	world.resources={"gold":10000,"wood":3000,"stone":3000,"food":900}
	var exams = State.Exams
	var uid: int = world.resident_register[0]["people"][0]["profile"]["id"]
	world.resident_register[0]["people"][0]["profile"]["skills"]=[920,920,920,920,920,920,920]
	_authorize_school_fixture(world)
	var chief: int = world.resident_register[1]["people"][0]["profile"]["id"]
	var deputy: int = world.resident_register[2]["people"][0]["profile"]["id"]
	world.academy["honors"].erase(str(uid))
	world.paused=false
	var clock: RefCounted = Clock.new(world)
	_check(exams.publish(world,1,6,8,8).is_empty(),"无法发布更高级考试")
	clock.advance(State.DAY_TICKS)
	_check(world.exams[0]["registered"].is_empty(),"未逐级取得资格即可报名")
	_check(exams.cancel(world,world.exams[0]).is_empty(),"未开考考期无法撤销")
	for kind: int in [0,1,2,3,4,5]:
		var start: int = world.current_day()
		_check(exams.publish(world,kind,start+5,start+7,12).is_empty(),"无法发布分级考试")
		var exam: Dictionary = world.exams.back()
		_check(exams.appoint(world,exam,chief,deputy).is_empty(),"无法任命独立主副考")
		clock.advance(6*State.DAY_TICKS)
		_check(exam["registered"].has(uid),"已具资格居民未报名")
		if kind==0:
			clock.advance(2*State.DAY_TICKS)
			_check(exam["phase"]=="active" and exam["alert"].contains("经费"),"未批拨款仍开考")
			var date: int = world.current_day()+2
			_check(exams.change(world,exam,date).is_empty() and exam["registered"].has(uid),"改期丢失原报名")
		var price: int = exams.budget(exam,maxi(exam["seats"],exam["registered"].size()))
		_check(exams.approve_budget(world,exam,price).is_empty(),"批准预算失败")
		world.resources["food"]=500
		clock.advance((int(exam["date"])-world.current_day()+1)*State.DAY_TICKS)
		_check(exam["phase"]=="review" and exams.grade(world,uid,kind/3)==kind%3,"未放榜资格已经生效或无法开考 %d %s" % [kind,exam["alert"]])
		if exam["phase"]!="review":
			return
		var saved: Dictionary = world.snapshot()
		var replay: RefCounted = State.from_snapshot(JSON.parse_string(JSON.stringify(saved)))
		_check(replay!=null and replay.snapshot()==saved,"待核榜的考试存档无法恢复")
		var before: Array = exam["results"].duplicate(true)
		_check(exams.recheck(world,exam).is_empty() and before==exam["results"],"复核改变了锁定的分数")
		var treasury: int = world.resources["gold"]
		var refund: int = exam["reserved"]-exam["spent"]
		_check(exams.post(world,exam).is_empty() and world.resources["gold"]==treasury+refund and exams.grade(world,uid,kind/3)==kind%3+1,"公榜资格或预算退款错误")
		_check(not exams.post(world,exam).is_empty(),"同一考期能重复放榜退款")
	_check(State.Academy.score(world,uid,1)>=38 and State.Academy.score(world,uid,0)>=38,"最高级录取未进入文武教习名单")


# 劳役验收：购买不改变居民与军需，半粮跨档，并在拆除后返还到独立池。
func _check_estate(store: RefCounted) -> void:
	var world: RefCounted = State.new()
	var idle: int = world.idle_workers()
	var gold: int = world.resources["gold"]
	_check(Estate.purchase(world) and world.resources["gold"] == gold - Estate.PRICE, "购买未准确扣金币")
	_check(world.population == 30 and world.dependents == 6 and world.idle_workers() == idle and world.estate_idle() == 1, "领主劳役错误并入居民")
	world.paused = false
	Clock.new(world).advance(State.DAY_TICKS)
	_check(world.resources["food"] == 165 and world.estate_food_remainder == 1, "半份口粮未结转")
	_check(store.save_world(world), "半份口粮存档失败")
	world = store.load_world()
	if world == null:
		_check(false, "半份口粮读档失败")
		return
	Clock.new(world).advance(State.DAY_TICKS)
	_check(world.resources["food"] == 149 and world.estate_food_remainder == 0 and world.last_food_ledger["needed"] == 15 and world.estate_food_report["paid"] == 1, "两日劳役扣粮不是1或混入居民")
	_check(world.assign_builders(1) and world.assign_estate_builders(1) and world.builders == 2 and world.estate_idle() == 0, "独立施工未使用共用槽位")
	_check(not world.assign_estate_builders(1) and world.assign_estate_builders(-1), "领主施工越过上限或无法调回")
	var farm: Dictionary = Build.execute(world, "b_farm", Vector2i(2, 4), "estate-farm")
	Clock.new(world).advance(2 * State.DAY_TICKS)
	var id: String = farm["building_id"]
	idle = world.idle_workers()
	_check(world.assign_estate_producers(id, 1) and world.idle_workers() == idle and world.estate_idle() == 0, "领主生产挤占了居民岗位")
	_check(not world.assign_producers(id, 0) and not world.assign_estate_producers(id, 1), "居民按钮误撤领主岗位或领主人手超配")
	_check(store.save_world(world) and store.load_world() != null, "独立分配无法读档")
	_check(Removal.execute(world, id, "estate-demolish")["ok"] and world.estate_idle() == 1 and world.estate_posts.is_empty(), "拆除后未释放领主岗位")
	var legacy: Dictionary = State.new().snapshot()
	legacy["version"] = 24
	for field: String in ["households", "population_report", "estate"]:
		legacy.erase(field)
	var migrated: RefCounted = State.from_snapshot(legacy)
	_check(migrated != null and migrated.households.size() == 12 and migrated.estate_workers == 0, "旧档迁移未补家庭或误发领主劳役")


# 测试入口：完成两组对账并关闭临时数据库。
func _run() -> void:
	var path: String = ProjectSettings.globalize_path("res://local_data/tests/population_%s.db" % Time.get_ticks_usec())
	var store: RefCounted = Store.new()
	if not store.open_store(path):
		quit(1)
		return
	_check_families(store)
	_check_retirement()
	_check_personal_growth()
	_check_education()
	_check_education_tiers()
	_check_national_academy()
	_check_exams()
	_check_succession()
	_check_child_heir()
	_check_contract_transfer()
	_check_migration_exit()
	_check_estate(store)
	store.close_store()
	DirAccess.remove_absolute(path)
	if not failed:
		print("POPULATION_PASS: families, immigration, births, adulthood, isolated labor, rations, save migration")
	quit(1 if failed else 0)
