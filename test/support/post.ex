defmodule ExpertAsh.Author do
  use Ash.Resource, domain: ExpertAsh.Blog, data_layer: Ash.DataLayer.Ets

  attributes do
    uuid_primary_key(:id)
    attribute(:full_name, :string, description: "Author's name.")
  end

  relationships do
    belongs_to(:manager, __MODULE__)
  end

  actions do
    defaults([:read])
  end
end

defmodule ExpertAsh.Post do
  use Ash.Resource, domain: ExpertAsh.Blog, data_layer: Ash.DataLayer.Ets

  attributes do
    uuid_primary_key(:id)

    attribute :title, :string do
      description("The post heading.")
    end

    attribute(:token, :string, writable?: false, sortable?: false)
  end

  relationships do
    belongs_to(:author, ExpertAsh.Author)
  end

  calculations do
    calculate(:headline, :string, expr(title))
  end

  aggregates do
    count(:author_count, :author, description: "Number of authors.")
  end

  actions do
    read :published do
      description("Published posts.")
      argument(:topic, :string, description: "Topic to match.")
      argument(:internal, :boolean, public?: false)
    end

    create :submit do
      accept([:title])
      argument(:notify, :boolean)
    end

    update :revise do
      accept([:title])
    end
  end

  code_interface do
    define(:list_posts, action: :published)
    define_calculation(:get_headline, calculation: :headline, args: [:_record])
  end
end

defmodule ExpertAsh.Blog do
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource(ExpertAsh.Author)

    resource ExpertAsh.Post do
      define(:publish, action: :submit)
    end
  end
end
