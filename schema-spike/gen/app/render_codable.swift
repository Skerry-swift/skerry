import SchemaOrg
func render(_ n: any JSONLDNode) -> String { (try? n.jsonLD()) ?? "<encoding failed>" }
