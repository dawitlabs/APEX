# KotlinSources

Four standalone Kotlin files, each isolating one failure mode for
`kotlin.compile`: valid, a parse error, a type error, and an import that no
local dependency provides.

They are deliberately not a Gradle project: `kotlin.compile` compiles files
directly with `kotlinc`, so these must stay free of a build script.
