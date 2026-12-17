-- 单词联想词网缓存：按词缓存形近 / 关联 / 同类 / 场景四层联想结果
CREATE TABLE IF NOT EXISTS hx_word_assoc (
  word VARCHAR(64) NOT NULL COMMENT '归一化小写单词',
  payload_json JSON NOT NULL COMMENT '四层联想词 JSON：similar/related/category/scene',
  provider_id BIGINT NULL COMMENT '生成所用模型 provider',
  model_name VARCHAR(128) NOT NULL DEFAULT '' COMMENT '生成所用模型名',
  created_at DATETIME NOT NULL,
  updated_at DATETIME NOT NULL,
  PRIMARY KEY (word)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='单词联想词网缓存';
