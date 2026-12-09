//! `diskmap PATH`: sizes of a folder's children.

fn main() {
    let folder = std::env::args().nth(1);
    println!("{}", shrew_collectors::diskmap::scan(folder.as_deref()));
}
