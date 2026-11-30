///|
/// 默认世界模板：一个房间 + 庭院 + 小研。
pub fn default_world() -> WorldState {
  let state = WorldState::new()
  state.add_place(
    Place::new(
      "home",
      "小研的房间",
      description="一间摆着书桌和软椅的小房间",
      neighbors=["garden"],
    ),
  )
  state.add_place(
    Place::new(
      "garden",
      "庭院",
      description="有花草和长椅的小院子",
      neighbors=["home"],
    ),
  )
  state.add_entity(
    Entity::new(
      "xiaoyan",
      "小研",
      kind="agent",
      location="home",
      description="住在房间里的少女",
    ),
  )
  state.add_entity(
    Entity::new(
      "cat",
      "团子",
      kind="pet",
      location="home",
      description="一只爱睡觉的猫",
    ),
  )
  state
}

///|
/// 解析世界定义 JSON。
pub fn parse_world(value : Json) -> WorldState raise WorldError {
  WorldState::from_json(value)
}
