"""Keep tests independent of local cloud credentials."""

from app.config import Settings

Settings.model_config["env_file"] = None
