///|
/// 一个由 supervisor 管理的子服务。
pub struct ServiceSpec {
  name : String
  cmd : String
  args : Array[String]
  env : Map[String, String]
  restart_delay_ms : Int32
  ready_delay_ms : Int32
  max_backoff_ms : Int32
}

///|
pub fn ServiceSpec::new(
  name : String,
  cmd : String,
  args~ : Array[String] = [],
  env~ : Map[String, String] = Map([]),
  restart_delay_ms~ : Int32 = 500,
  ready_delay_ms~ : Int32 = 300,
  max_backoff_ms~ : Int32 = 30000,
) -> ServiceSpec {
  { name, cmd, args, env, restart_delay_ms, ready_delay_ms, max_backoff_ms, }
}

///|
pub fn ServiceSpec::args(self : ServiceSpec) -> Array[String] {
  self.args
}
