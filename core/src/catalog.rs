use serde::Deserialize;
use std::collections::HashMap;

pub const CATALOG_JSON: &str = include_str!("../catalog.json");

#[derive(Debug, Clone, Deserialize)]
pub struct Catalog {
    pub schema: u32,
    pub tinyasr_commit: String,
    pub model_revision: String,
    pub github_base: String,
    pub huggingface_base: String,
    pub assets: Vec<Asset>,
    pub packs: Vec<Pack>,
    pub languages: Vec<Language>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Asset {
    pub id: String,
    pub file: String,
    pub output: String,
    pub size: u64,
    pub sha256: String,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Pack {
    pub id: String,
    pub file: String,
    pub size: u64,
    pub sha256: String,
    pub languages: Vec<String>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Language {
    pub code: String,
    pub name: String,
    #[serde(rename = "nativeName")]
    pub native_name: String,
    pub pack: String,
    #[serde(default)]
    pub primary: bool,
}

impl Catalog {
    pub fn parse(json: &str) -> Result<Self, serde_json::Error> {
        serde_json::from_str(json)
    }

    pub fn bundled() -> Result<Self, serde_json::Error> {
        Self::parse(CATALOG_JSON)
    }

    /// Packs referenced by languages, in catalog order, each once.
    pub fn required_packs(&self) -> Vec<&Pack> {
        let by_id: HashMap<&str, &Pack> = self.packs.iter().map(|p| (p.id.as_str(), p)).collect();
        let mut seen = HashMap::new();
        let mut out = Vec::new();
        for language in &self.languages {
            if let Some(pack) = by_id.get(language.pack.as_str()) {
                if seen.insert(pack.id.as_str(), ()).is_none() {
                    out.push(*pack);
                }
            }
        }
        out
    }

    pub fn language(&self, code: &str) -> Option<&Language> {
        self.languages
            .iter()
            .find(|language| language.code.eq_ignore_ascii_case(code))
    }

    pub fn pack(&self, id: &str) -> Option<&Pack> {
        self.packs.iter().find(|pack| pack.id == id)
    }

    pub fn asset(&self, id: &str) -> Option<&Asset> {
        self.assets.iter().find(|asset| asset.id == id)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    #[test]
    fn catalog_is_valid_and_fully_linked() {
        let catalog = Catalog::bundled().expect("catalog parses");
        assert_eq!(catalog.schema, 1);
        assert_eq!(catalog.languages.len(), 73);
        assert!(catalog.languages.iter().filter(|l| l.primary).count() == 2);

        let pack_ids: HashSet<&str> = catalog.packs.iter().map(|p| p.id.as_str()).collect();
        let mut language_codes = HashSet::new();
        for language in &catalog.languages {
            assert!(
                pack_ids.contains(language.pack.as_str()),
                "{} points at missing pack {}",
                language.code,
                language.pack
            );
            assert!(
                language_codes.insert(language.code.as_str()),
                "duplicate language code {}",
                language.code
            );
        }

        let persian = catalog.language("fa").expect("fa exists");
        let english = catalog.language("en").expect("en exists");
        assert_eq!(persian.pack, "fa");
        assert_eq!(english.pack, "en-ru-uk");
        assert!(catalog.asset("vad").is_some());
        assert!(catalog.asset("para").is_some());
        assert!(Catalog::bundled().unwrap().required_packs().len() >= 30);
    }
}
