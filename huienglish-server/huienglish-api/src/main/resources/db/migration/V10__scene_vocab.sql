-- 场景词汇：AI 生成的场景清单缓存（全局单份，按页/场景缓存复用）
CREATE TABLE IF NOT EXISTS hx_scene_catalog (
  catalog_key VARCHAR(32) NOT NULL COMMENT '清单缓存键，默认 default',
  payload_json JSON NOT NULL COMMENT '场景清单 JSON：{"scenes":[{"key","nameEn","nameZh","icon","desc"}]}',
  provider_id BIGINT NULL COMMENT '生成所用模型 provider',
  model_name VARCHAR(128) NOT NULL DEFAULT '' COMMENT '生成所用模型名',
  created_at DATETIME NOT NULL,
  updated_at DATETIME NOT NULL,
  PRIMARY KEY (catalog_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='AI 场景清单缓存';

-- 场景词汇：按场景缓存 AI 生成的分组单词（组内含单词/释义/例句）
CREATE TABLE IF NOT EXISTS hx_scene_words (
  scene_key VARCHAR(64) NOT NULL COMMENT '场景 key（来自场景清单）',
  payload_json JSON NOT NULL COMMENT '分组词汇 JSON：{"groups":[{"title","hint","words":[{"word","gloss","example","exampleZh"}]}]}',
  provider_id BIGINT NULL COMMENT '生成所用模型 provider',
  model_name VARCHAR(128) NOT NULL DEFAULT '' COMMENT '生成所用模型名',
  created_at DATETIME NOT NULL,
  updated_at DATETIME NOT NULL,
  PRIMARY KEY (scene_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='AI 场景分组词汇缓存';
