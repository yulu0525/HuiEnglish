-- 单词 AI 例句缓存：按词缓存多条不同场景例句（英文原句 + 中文翻译 + 场景标签）
CREATE TABLE IF NOT EXISTS hx_word_examples (
  word VARCHAR(64) NOT NULL COMMENT '归一化小写单词',
  payload_json JSON NOT NULL COMMENT '例句 JSON：{"examples":[{"en":"...","zh":"...","scene":"..."}]}',
  provider_id BIGINT NULL COMMENT '生成所用模型 provider',
  model_name VARCHAR(128) NOT NULL DEFAULT '' COMMENT '生成所用模型名',
  created_at DATETIME NOT NULL,
  updated_at DATETIME NOT NULL,
  PRIMARY KEY (word)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='单词 AI 例句缓存';
