## 文件用途：生成居民的个人潜力、技能和职业档案，并校验存档。
extends RefCounted

const TRAITS: Array[String] = ["force","wisdom","trade","craft","rural","social","planning"]
const TITLES: Array[String] = ["武力","智慧","商业","工艺","农渔","交涉","统筹"]
const ROLES: Dictionary = {"":"尚未从业","public":"公役","road":"道路工班","building":"民建工班","shop":"商铺经营","shop_lead":"商铺管事","shop_trainee":"商铺见习","road_lead":"道路工头","fish":"捕鱼","farm":"耕作","labor":"杂工","training":"学习","retired":"退休"}
const MAX_ID: int = 10000000
const WISDOM: int = 1
const TRADE: int = 2
const CRAFT: int = 3
const RURAL: int = 4
const SOCIAL: int = 5
const PLANNING: int = 6
const ROLE_ABILITY: Dictionary = {"public":PLANNING,"road":CRAFT,"building":CRAFT,"shop":TRADE,"shop_lead":TRADE,"shop_trainee":TRADE,"road_lead":CRAFT,"fish":RURAL,"farm":RURAL,"labor":CRAFT}


# 人员档案：按独立随机通道生成钟形潜力，原有成年人带少量基础经验。
static func create(world: RefCounted,adult: bool) -> Dictionary:
	var uid: int = world.next_resident_id
	world.next_resident_id+=1
	var seed: int = world.household_economy.get("seed",61403)
	var potential: Array[int] = []
	var skills: Array[int] = []
	for ability: int in range(TRAITS.size()):
		var sum: int = 0
		for draw: int in range(3):
			sum+=posmod(hash(Vector3i(seed,uid,ability*3+draw)),101)
		potential.append(roundi(sum/3.0))
		skills.append(120+posmod(hash(Vector3i(seed,uid,101+ability)),141) if adult else 0)
	return {"id":uid,"potential":potential,"skills":skills,"role":"","days":0,"work_day":0,"training":0,"experience":[0,0,0,0,0,0,0],"path":-1,"next_review":0,"milestones":[]}


# 旧档迁移：按原有户序、成员序和历史顺序补编号，已经有编号的档案原样保留。
static func fill(world: RefCounted) -> void:
	for entry: Dictionary in world.resident_register:
		for person: Dictionary in entry["people"]:
			if not person.has("profile"):
				person["profile"]=create(world,person["majority"]<=world.current_day())
	for entry: Dictionary in world.resident_exits.values():
		for person: Dictionary in entry["people"]:
			if not person.has("profile"):
				person["profile"]=create(world,person["majority"]<=person["day"])


# 数值核对：技能以十分之一点保存，经验和选择周期使用游戏日。
static func normalize(raw: Variant,day: int) -> Dictionary:
	if not raw is Dictionary or raw.size()!=11:
		return {}
	if not _whole(raw.get("id"),1,MAX_ID) or raw.get("role") not in ROLES:
		return {}
	if not raw.get("potential") is Array or raw["potential"].size()!=TRAITS.size() or not raw.get("skills") is Array or raw["skills"].size()!=TRAITS.size():
		return {}
	var potential: Array[int] = []
	var skills: Array[int] = []
	var experience: Array[int] = []
	if not raw.get("experience") is Array or raw["experience"].size()!=TRAITS.size():
		return {}
	for ability: int in range(TRAITS.size()):
		if not _whole(raw["potential"][ability],0,100) or not _whole(raw["skills"][ability],0,1000):
			return {}
		potential.append(int(raw["potential"][ability]))
		skills.append(int(raw["skills"][ability]))
		if not _whole(raw["experience"][ability],0,day):
			return {}
		experience.append(int(raw["experience"][ability]))
	for key: String in ["days","work_day","training","next_review"]:
		if not _whole(raw.get(key),0,day+7):
			return {}
	if not _whole(raw.get("path"),-1,TRAITS.size()-1):
		return {}
	var milestones: Variant = raw.get("milestones")
	if not milestones is Array or milestones.size()>12:
		return {}
	for line: Variant in milestones:
		if not line is String or line.length()>100:
			return {}
	return {"id":int(raw["id"]),"potential":potential,"skills":skills,"role":raw["role"],"days":int(raw["days"]),"work_day":int(raw["work_day"]),"training":int(raw["training"]),"experience":experience,"path":int(raw["path"]),"next_review":int(raw["next_review"]),"milestones":milestones.duplicate()}


# 编号校验：活跃成员和历史成员共用编号空间，防止同一人读档后成为两份档案。
static func validate_ids(world: RefCounted,raw_next: Variant) -> bool:
	if not _whole(raw_next,1,MAX_ID):
		return false
	var used: Dictionary = {}
	for entry: Dictionary in world.resident_register+world.resident_exits.values():
		for person: Dictionary in entry["people"]:
			var id: int = person["profile"]["id"]
			if used.has(id) or id>=int(raw_next):
				return false
			used[id]=true
	world.next_resident_id=int(raw_next)
	return true


# 户册摘要：显示各项先天潜力与当前技能，并保留实际职业和培养进度。
static func display(profile: Dictionary) -> String:
	var pairs: PackedStringArray = []
	for index: int in range(TRAITS.size()):
		pairs.append("%s %d/%.1f" % [TITLES[index],profile["potential"][index],profile["skills"][index]/10.0])
	var direction: String = TITLES[profile["path"]] if profile["path"]>=0 else "待选择"
	return "职业 %s · 方向 %s · 从业 %d 日 · 学习 %d 日\n潜力/技能：%s" % [ROLES[profile["role"]],direction,profile["days"],profile["training"],"　".join(pairs)]


# 整数兼容：JSON 数字可能以浮点恢复，允许范围内的整数值。
static func _whole(value: Variant,low: int,high: int) -> bool:
	return typeof(value) in [TYPE_INT,TYPE_FLOAT] and is_finite(float(value)) and floor(float(value))==value and value>=low and value<=high



# 日用工：按共享劳力账分配个人岗位，役务优先，受雇与自家岗位都占一人。
static func assign(world: RefCounted,jobs: Array[Dictionary],contracts: Dictionary,builders: Dictionary,day: int) -> void:
	for job: Dictionary in jobs:
		var owner: int = job["id"]
		var profiles: Array[Dictionary] = []
		var retired: int = int(world.retired_residents.get(str(owner),0))
		for person: Dictionary in world.resident_register[owner]["people"]:
			var profile: Dictionary = person["profile"]
			if person["majority"]>day:
				continue
			if retired>0 and world.Register.age(person,day)>=world.Lifecycle.RETIREMENT_AGE:
				retired-=1
				profile["role"]="retired"
				continue
			profiles.append(profile)
		var tasks: Dictionary = {"road":contracts.get(owner,0),"public":job["assigned"],"building":builders.get(owner,0)}
		var own: Dictionary = job.get("own_tasks",{})
		for role: String in ["shop","fish","farm"]:
			tasks[role]=int(own.get(role,0))+int(job.get("hired_tasks",{}).get(role,0))
		tasks["labor"]=job["workers"]
		var teams: Dictionary = {}
		for role: String in tasks:
			for slot: int in range(int(tasks[role])):
				if profiles.is_empty():
					break
				var ability: int = ROLE_ABILITY[role]
				var index: int = _choose_worker(profiles,ability,role)
				var profile: Dictionary = profiles.pop_at(index)
				var team: Array = teams.get(role,[])
				team.append(profile)
				teams[role]=team
				_record_work(profile,role,day)
		job["teams"]=teams
		var external: Dictionary = {}
		for role: String in job.get("hired_tasks",{}):
			var team: Array = teams.get(role,[])
			var count: int = mini(team.size(),job["hired_tasks"][role])
			external[role]=team.slice(team.size()-count)
			teams[role]=team.slice(0,team.size()-count)
		job["external_teams"]=external
	var by_owner: Dictionary = {}
	for job: Dictionary in jobs:
		by_owner[job["id"]]=job["external_teams"]
		by_owner[job["id"]]["road_staff"]=job["teams"].get("road",[]).duplicate()
	for job: Dictionary in jobs:
		var hired: Dictionary = job.get("employs",{})
		for role: String in hired:
			var current: Array = job["teams"].get(role,[])
			for worker: int in hired[role]:
				var staff: Array = by_owner[worker].get(role,[])
				if not staff.is_empty():
					current.append(staff.pop_front())
			job["teams"][role]=current
		if job.has("shop_id"):
			_shop_roles(world,job,day)
	for order: Dictionary in world.royal_works["roads"]:
		if not order.has("hire") or order["hire"]["paid_day"]!=day:
			continue
		var crew: Array[Dictionary] = []
		for key: String in order["hire"]["crew"]:
			var household: int = int(key)
			# 工班按报名户和工班总量查找，避免一名工头同时管理两处工地。
			var local: Dictionary = by_owner.get(household,{})
			var candidates: Array = local.get("road_staff",[])
			var amount: int = mini(candidates.size(),order["hire"]["crew"][key])
			for index: int in range(amount):
				crew.append(candidates.pop_front())
		_select_lead(crew,"road_lead",CRAFT,day)


# 商铺岗位：从实际当班者中选管事，并让较少经验的伙计在同一班次随岗见习。
static func _shop_roles(world: RefCounted,job: Dictionary,day: int) -> void:
	var team: Array = job["teams"].get("shop",[])
	var lead: Dictionary = _select_lead(team,"shop_lead",TRADE,day)
	if team.size()<2:
		return
	var best: Dictionary = {}
	var score: int = -1
	var seed: int = world.household_economy.get("seed",61403)
	for profile: Dictionary in team:
		if profile==lead or profile["skills"][TRADE]>=450:
			continue
		var luck: int = posmod(hash(Vector3i(seed,day/7,profile["id"])),7)-3
		var value: int = opportunity_score(profile,TRADE,65,profile["experience"][TRADE])+luck
		if value>score:
			score=value
			best=profile
	if best.is_empty():
		return
	best["role"]="shop_trainee"
	_learn(best,TRADE,2)
	_note(best,"第%d日 获得店铺见习机会" % day)


# 任用比较：准备度体现有带班工具和实际到岗，潜力与表现共同决定带班人。
static func _select_lead(team: Array,position: String,ability: int,day: int) -> Dictionary:
	var chosen: Dictionary = {}
	var best: int = -1
	for profile: Dictionary in team:
		var score: int = opportunity_score(profile,ability,65,profile["experience"][ability])
		if profile["skills"][ability]<280 or profile["experience"][ability]<7 or score<42:
			continue
		if score>best or (score==best and profile["id"]<chosen["id"]):
			chosen=profile
			best=score
	if not chosen.is_empty():
		chosen["role"]=position
		_learn(chosen,PLANNING,2)
		_note(chosen,"第%d日 %s" % [day,"出任道路工头" if position=="road_lead" else "出任商铺管事"])
	return chosen


# 岗位择优：正在从事此职业和适配培养方向的人略占优势，同分按个人编号。
static func _choose_worker(profiles: Array[Dictionary],ability: int,role: String) -> int:
	var best: int = 0
	var highest: int = -1
	for index: int in range(profiles.size()):
		var profile: Dictionary = profiles[index]
		var score: int = opportunity_score(profile,ability,45,profile["experience"][ability]) + int(ROLE_ABILITY.get(profile["role"],-1)==ability)*5 + int(profile["path"]==ability)*5
		if score>highest or (score==highest and profile["id"]<profiles[best]["id"]):
			highest=score
			best=index
	return best


# 竞争分数：实际技能、潜力、准备度和相关经历依次加权，输出整数便于复算。
static func opportunity_score(profile: Dictionary,ability: int,preparation: int,experience: int) -> int:
	return roundi(profile["skills"][ability]*0.04+profile["potential"][ability]*0.25+clampi(preparation,0,100)*0.20+mini(100,experience*2)*0.15)


# 工作经验：同一人同一游戏日只记一次实际工作，熟练后增长逐步放缓。
static func _record_work(profile: Dictionary,role: String,day: int) -> void:
	if profile["work_day"]>=day:
		return
	profile["work_day"]=day
	profile["role"]=role
	profile["days"]+=1
	var ability: int = ROLE_ABILITY[role]
	profile["experience"][ability]+=1
	_learn(profile,ability,3)
	if role=="public" or role=="road" or role=="shop":
		_learn(profile,PLANNING if role!="public" else WISDOM,2)


# 工作成果：只让实际当班人员贡献，基础水平沿用原产出，小幅奖励熟练度。
static func efficiency(job: Dictionary,role: String) -> float:
	var team: Array = job.get("teams",{}).get(role,[])
	if team.is_empty():
		return 1.0
	var skill: int = 0
	for profile: Dictionary in team:
		skill+=int(profile["skills"][ROLE_ABILITY[role]])+int(profile["role"]=="shop_lead")*50
	return 1.0+clampf((skill/float(team.size())-250.0)/5000.0,0.0,0.15)


# 家庭发展：保住口粮与现金缓冲，一户每日最多支付一人短训，并可利用家业陪学。
static func develop(world: RefCounted,jobs: Array[Dictionary],day: int,studied: Dictionary = {}) -> void:
	for job: Dictionary in jobs:
		var owner: int = job["id"]
		var family: Dictionary = world.household_economy["families"][owner]
		var members: Array = world.resident_register[owner]["people"]
		var resources: Array[int] = [0, mini(75,int(family["cash"])/4), 70 if job.has("shop_id") else 0, 60 if job["teams"].has("road") else 15, mini(70,int(job["land"])*4+int(family["boats"])*20), 35 if job.has("shop_id") else 10, 30]
		var funding: bool = family["cash"]>=80+members.size()*4 and job["due"]==0
		var chosen: Dictionary = {}
		var best: int = -1
		for person: Dictionary in members:
			var profile: Dictionary = person["profile"]
			if profile["role"]=="retired":
				continue
			if profile["next_review"]<=day:
				_review(profile,resources,job["due"]>0,day)
			if person["majority"]<=day or profile["path"]<0 or studied.has(str(profile["id"])):
				continue
			var focus: int = profile["path"]
			if resources[focus]>=40:
				_learn(profile,focus,2)
			var score: int = opportunity_score(profile,focus,resources[focus],profile["training"])
			if score>best:
				best=score
				chosen=profile
		if funding and not chosen.is_empty():
			family["cash"]-=2
			family["income"]-=2
			chosen["training"]+=1
			chosen["role"]="training"
			_learn(chosen,chosen["path"],6)
			if chosen["training"]==1:
				_note(chosen,"第%d日 家庭出资学习%s" % [day,TITLES[chosen["path"]]])
		for role: String in ["shop","road"]:
			for profile: Dictionary in job["teams"].get(role,[]):
				_note_progress(profile,role,day)


# 方向评估：考虑家业练习条件与个人长处，换方向需超过原方向六分。
static func _review(profile: Dictionary,resources: Array[int],hardship: bool,day: int) -> void:
	profile["next_review"]=day+7
	var current: int = profile["path"]
	var strongest: int = current
	var best: int = -1 if current<0 else _direction_score(profile,resources,current)+6
	for index: int in range(1,TRAITS.size()):
		if index==current:
			continue
		var score: int = _direction_score(profile,resources,index)
		if hardship and ROLE_ABILITY.get(profile["role"],-1)==index:
			score+=15
		if score>best:
			best=score
			strongest=index
	profile["path"]=strongest


# 发展方向：潜力和现有技艺占大头，家业会改变在本户习得技艺的机会。
static func _direction_score(profile: Dictionary,resources: Array[int],ability: int) -> int:
	return roundi(profile["potential"][ability]*0.50+profile["skills"][ability]*0.025+resources[ability]*0.25)


# 技能步长：采用整数小数位，天赋、投入时数与熟练衰减共同决定增长。
static func _learn(profile: Dictionary,ability: int,practice: int) -> void:
	var old: int = profile["skills"][ability]
	var rate: float = (0.55+profile["potential"][ability]/100.0)*(1.0-old/1150.0)
	profile["skills"][ability]=mini(1000,old+maxi(1,roundi(practice*rate)))


# 履历记录：工作积累达到要求时记录见习或可任管事、工头的资格。
static func _note_progress(profile: Dictionary,role: String,day: int) -> void:
	var ability: int = ROLE_ABILITY[role]
	var score: int = opportunity_score(profile,ability,45,profile["experience"][ability])
	if role=="shop" and score>=32:
		_note(profile,"第%d日 商铺见习" % day)
	if score>=48 and profile["skills"][ability]>=350:
		_note(profile,"第%d日 %s" % [day,"具备管事资格" if role=="shop" else "具备工头资格"])


# 节点去重：同类经历保留首次取得的日期。
static func _note(profile: Dictionary,message: String) -> void:
	var event: String = message.get_slice(" ",1)
	for previous: String in profile["milestones"]:
		if previous.get_slice(" ",1)==event:
			return
	profile["milestones"].append(message)
	if profile["milestones"].size()>12:
		profile["milestones"].pop_front()
