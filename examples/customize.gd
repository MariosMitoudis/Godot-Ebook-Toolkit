extends Control
## Shows the two ways to extend the addon: txt_format.gd adds a file format, and
## quote_renderer.gd (set in the Ebook's layout, under Renderers) changes how quotes look.

const STORY := """# The Lighthouse

The keeper climbed the stairs every evening at six, and every evening the light answered.

> A lamp does not ask who is out there. It only makes sure they can be found.

She wrote that in the log on the first night, and never crossed it out.

# The Letter

In spring a letter came, addressed only to the light."""


func _ready() -> void:
	BookDocument.add_format(preload("txt_format.gd"))
	# Books can come from memory too. The name tells which format it is.
	%Ebook.open_buffer(STORY.to_utf8_buffer(), "", "story.txt")
